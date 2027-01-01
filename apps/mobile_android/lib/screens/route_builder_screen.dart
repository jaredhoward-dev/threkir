import 'dart:async';
import 'dart:math' as math;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:core_models/core_models.dart' show DistanceUnit;
import 'package:flutter/foundation.dart'
    show ValueListenable, listEquals, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart'
    show
        AppInsets,
        AppMotion,
        AppRadius,
        AppSearchField,
        AppSemanticColors,
        AppSpace,
        ChoiceChipOption,
        ChoiceChipRow,
        FieldColumn,
        ListCard,
        MapBarTitle,
        MapChromeInsets,
        MapControlSeat,
        MapFirstPage,
        MapRoundButton,
        ReaderPlaceDot,
        ReportSize,
        SheetScaffold,
        syncMotionLoop,
        wrappingChoiceChip;
import 'package:uuid/uuid.dart';

import '../auth_error.dart';
import '../backend_timeout.dart';
import '../elevation.dart';
import '../geocoding.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/list_format.dart';
import '../local_route_store.dart';
import '../map_zoom_step.dart';
import '../preferences.dart';
import '../pro_sellable.dart';
import '../quiet_location.dart';
import '../rate_limit_errors.dart';
import '../rate_limit_message.dart';
import '../route_art.dart';
import '../route_generate_client.dart';
import '../route_loop.dart';
import '../route_overlap.dart';
import '../routing.dart';
import '../social_service.dart';
import '../run_stats.dart' show haversineMetres;
import '../typed_decimal.dart';
import '../widgets/app_bar_actions.dart';
import '../column_limits.dart' show columnLength;
import '../widgets/char_limit_counter.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/confirm_discard.dart';
import '../widgets/error_state.dart';
import '../widgets/live_run_map.dart'
    show
        basemapTileLayer,
        basemapVoidColour,
        currentBasemapIsDark,
        currentTileUrl,
        mapDraftLine,
        mapOverlapLine,
        solidMapLine;
import '../widgets/locate_problem.dart';
import '../widgets/map_attribution.dart';
import '../widgets/park_course_map.dart' show animateCameraFit;
import '../widgets/snap_to_start.dart';
import '../widgets/top_banner.dart';
import '../widgets/place_search_panel.dart';
import '../widgets/pro_upsell_link.dart';

/// Full-screen in-app route builder. Phase 3 "In-app route builder
/// (free)" — the mobile counterpart of `apps/web/src/lib/components/
/// RouteBuilder.svelte`.
///
/// Shipped features:
/// - tap-to-place waypoints, OSRM-snapped (foot / car) or straight
/// - long-press a waypoint to drag-reshape — pan to move, release to
///   commit + re-fetch the snapped polyline
/// - tap near the start (when 3+ waypoints placed) snaps the loop closed
///   and shows a pulsing halo on the start marker as the affordance
/// - "Locate me" FAB centers on the user's current GPS position
/// - place-name search over the map's top edge — debounced MapTiler geocoding,
///   tap a result to fly the camera there
/// - elevation gain in the status row, sampled at up to 100 points per
///   re-route via Open-Meteo
/// - out-and-back overlap is rendered as a purple over-stroke on the
///   retraced sections
/// - undo / clear / save (name + public toggle → ApiClient.saveRoute
///   + LocalRouteStore.save, then pops with the new route)
///
/// Pure helpers (`routing.dart`, `elevation.dart`, `geocoding.dart`,
/// `route_overlap.dart`, `widgets/snap_to_start.dart`) are unit-tested
/// in isolation; this screen is the integration glue.
class RouteBuilderScreen extends StatefulWidget {
  final ApiClient apiClient;
  final LocalRouteStore routeStore;
  final LatLng? initialCenter;

  /// Optional social service for fetching the user's clubs. When
  /// provided, the SaveRouteDialog renders a "Save to" picker so a
  /// route can be created against a club library directly. Mirrors
  /// web's `?club=<id>` URL parameter on `/routes/new` plus a
  /// dropdown — mobile lacks an equivalent URL surface, so the
  /// picker is the universal entry point regardless of where the
  /// builder was launched from.
  final SocialService? social;

  /// Optional pre-selected club. When non-null, the SaveRouteDialog
  /// opens with this club already chosen in the "Save to" picker —
  /// the equivalent of landing on `/routes/new?club=<id>` on web.
  /// The user can still switch to Personal or a different club from
  /// the picker; nothing is locked.
  final String? initialClubId;

  /// Test seams — production passes null and each helper uses its
  /// dart:io fetcher / OS geolocator default.
  final OsrmFetcher? osrmFetcher;
  final RouteGenerateFn? routeGenerateFn;
  final Future<bool> Function()? routeGenAvailableFn;
  final ElevationFetcher? elevationFetcher;
  final GeocodingFetcher? geocodingFetcher;
  final Future<void> Function(cm.Route route)? saveRouteFn;
  final Future<Position> Function()? locateFn;

  /// Test seam for the fixes the builder centres on when it opens. Production
  /// passes null and reads [quietPositionFixes], which never prompts.
  @visibleForTesting
  final Stream<Position> Function()? initialFixesFn;

  /// Test seam — when non-null, [_loadClubs] reads from this instead
  /// of calling into [social]. Lets widget tests drive the dialog's
  /// club picker without booting a real SocialService / Supabase.
  final Future<List<RouteClubChoice>> Function()? clubChoicesLoader;

  /// Test seam — overrides [isOsrmSnapAvailable] so a widget test can
  /// exercise the degraded (no road-snapping) path without a release
  /// build. Production passes null.
  @visibleForTesting
  final bool? snapAvailableOverride;

  const RouteBuilderScreen({
    super.key,
    required this.apiClient,
    required this.routeStore,
    this.initialCenter,
    this.social,
    this.initialClubId,
    this.osrmFetcher,
    this.routeGenerateFn,
    this.routeGenAvailableFn,
    this.elevationFetcher,
    this.geocodingFetcher,
    this.saveRouteFn,
    this.locateFn,
    this.initialFixesFn,
    this.clubChoicesLoader,
    this.snapAvailableOverride,
  });

  @override
  State<RouteBuilderScreen> createState() => _RouteBuilderScreenState();
}

class _RouteBuilderScreenState extends State<RouteBuilderScreen>
    with SingleTickerProviderStateMixin {
  final MapController _map = MapController();
  late final AnimationController _move;

  // Where the camera opens, decided once before the first frame so the map
  // never shows one place and then jumps to another it already knew about.
  late final ({LatLng centre, double zoom}) _opening = _openingCamera();

  // Set by anything that puts the camera where the runner wants it — a pan,
  // a search result, the Locate button, a placed waypoint — after which a
  // late on-open fix must not drag it away.
  bool _cameraClaimed = false;

  /// True from a generated loop landing until the runner moves the map or
  /// edits the route: while it holds, the camera keeps the whole loop inside
  /// [_clearMapInsets] as the card under it is measured.
  bool _framingLoop = false;
  bool _mapReady = false;
  LatLng? _pendingFix;

  /// The reader's place from the round Locate, drawn as [ReaderPlaceDot].
  LatLng? _readerPlace;

  /// Why Locate could not place the reader: a note over the mode row,
  /// never a banner over the map, with Open settings for a refusal for good.
  LocateProblem? _locateProblem;
  StreamSubscription<Position>? _openingFixes;

  // Waypoint + polyline state.
  final List<cm.Waypoint> _waypoints = [];
  List<cm.Waypoint> _polyline = const [];
  double _distanceM = 0;
  double _elevationGainM = 0;
  List<OverlapSpan> _overlapSpans = const [];

  // Draw mode (route art, decisions § 2263): a drag on the map draws a
  // shape that is matched to roads and paths instead of panning.
  bool _drawing = false;
  final List<LatLng> _stroke = [];
  Offset? _lastStrokeOffset;

  /// The score of the last drawing matched, kept until the route stops
  /// being that drawing.
  ArtFidelity? _artFidelity;
  _LoopNotice? _loopNotice;

  /// The last loop asked for, which the dialog opens on next time.
  _LoopAsk? _lastLoopAsk;

  /// The loop on its way. A run that is no longer this one draws nothing.
  _LoopRun? _loopRun;

  bool get _generating => _loopRun != null;

  // Mode toggle + in-flight flags.
  RouteBuilderMode _mode = RouteBuilderMode.trail;
  bool _routing = false;
  bool _saving = false;

  /// Whether OSRM road-snapping is available in this build. `false` on
  /// a release build with no `OSRM_URL` (the privacy guard forbids the
  /// uncontracted public demo). When false the builder degrades to
  /// straight-line placement so a map tap always drops a pin, instead
  /// of the prod guard throwing out of `snapToRoad` / `fetchRouteThrough`
  /// and silently swallowing the tap (the "trail/road taps do nothing"
  /// bug). Evaluated once — the dotenv value is stable at runtime.
  late final bool _snapAvailable =
      widget.snapAvailableOverride ?? isOsrmSnapAvailable();

  /// Latches after the "snapping unavailable" disclosure shows once.
  bool _snapUnavailableNoted = false;

  /// Placement + routing behave as a straight line whenever the user
  /// picked Straight OR road-snapping is unavailable in this build.
  bool get _effectiveStraight =>
      _mode == RouteBuilderMode.straight || !_snapAvailable;

  /// Disclose — once — that road-snapping is unavailable, so the user
  /// understands why trail/road pins land exactly where tapped and the
  /// line runs straight between them. No-op when snapping works, when
  /// already disclosed, or in a plain Straight-mode session.
  void _maybeNoteSnapUnavailable() {
    if (_snapAvailable ||
        _snapUnavailableNoted ||
        _mode == RouteBuilderMode.straight) {
      return;
    }
    _snapUnavailableNoted = true;
    if (!mounted) return;
    showTopBanner(
      context,
      AppLocalizations.of(context).routeBuilderSnapUnavailable,
    );
  }

  /// Monotonic counter incremented on every `_rerouteThrough` entry.
  /// Each routing pass captures `_routeGeneration` at start, threads
  /// it into `fetchRouteThrough` as a cancellation gate, and drops
  /// its result if the gate fires (which happens whenever the user
  /// places another pin, drags a marker, or hits clear / undo
  /// before the previous routing pass completes). Mirrors web's
  /// `routeVersion` counter on RouteBuilder.svelte.
  int _routeGeneration = 0;

  /// Reused across re-routes so re-snapping after a new pin only fetches
  /// the one new segment, not every prior one. See [RouteSegmentCache].
  final RouteSegmentCache _segmentCache = RouteSegmentCache();

  // Drag state. When the user long-presses a marker, we enter drag
  // mode; subsequent map taps move that waypoint until the user taps
  // the marker again or hits the cancel chip.
  int? _dragIndex;

  // Place search.
  final TextEditingController _searchCtl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  List<PlaceResult> _searchResults = const [];
  // Held apart from an empty result set so the dropdown can say the
  // search FAILED rather than claim the place does not exist.
  bool _searchUnavailable = false;

  /// True while the search TextField is focused — the keyboard is
  /// up. We hide the bottom mode toggle in this state so it doesn't
  /// crowd the search-results dropdown.
  bool _searchFocused = false;

  /// The map's height, so the results scroll inside it, above the keyboard,
  /// rather than running on under the panel.
  double _mapHeight = double.infinity;

  /// What stands under the control stack: the footer and the credit, which
  /// both grow with the text size.
  double _footerHeight = 0;
  double _creditHeight = 0;

  /// The search field over the map's top, which grows the same way.
  double _searchHeight = 0;
  double _modesHeight = 0;

  /// The system bars the map runs under, from the page's template.
  EdgeInsets _mapChrome = EdgeInsets.zero;

  Timer? _searchDebounce;
  bool _searchOpen = false;

  // Club picker state for the SaveRouteDialog. Loaded in initState so
  // by the time the user finishes building + taps Save the list is
  // already there. Null until a read has answered: the save dialog then
  // reads them itself and says so if it can't.
  List<RouteClubChoice>? _clubChoices;

  /// Who was signed in when the builder opened: what is drawn here is theirs
  /// whoever is signed in at the save (decisions § 3490).
  late final String? _openedBy;

  /// With nobody signed in when it opened, whoever saves it.
  String? get _drawnBy => _openedBy ?? widget.routeStore.account;

  bool get _anotherSignedIn {
    final account = widget.routeStore.account;
    return account != null && account != _drawnBy;
  }

  @override
  void initState() {
    super.initState();
    _openedBy = widget.routeStore.account;
    _move = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
    );
    _loadClubs();
    if (widget.initialCenter == null) _centreOnRunner();
    _searchFocus.addListener(() {
      if (!mounted) return;
      setState(() => _searchFocused = _searchFocus.hasFocus);
    });
    // The builder opens in Trail mode; if this build can't snap
    // (release with no OSRM_URL), tell the user up front rather than
    // letting them wonder why pins don't follow roads. Post-frame so
    // the Overlay showTopBanner needs is mounted.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeNoteSnapUnavailable();
    });
  }

  Future<void> _loadClubs() async {
    try {
      await _readClubs();
    } catch (e) {
      debugPrint('RouteBuilder._loadClubs failed: $e');
    }
  }

  Future<List<RouteClubChoice>> _readClubs() async {
    final loader = widget.clubChoicesLoader ?? _defaultClubsLoader;
    return _clubChoices = await loader().timeout(kBackendLoadTimeout);
  }

  Future<List<RouteClubChoice>> _defaultClubsLoader() async {
    final social = widget.social;
    if (social == null) return const [];
    final clubs = await social.fetchMyClubs();
    // Only clubs the user is actively a member of can hold routes.
    // Pending memberships and non-member viewers are excluded server-
    // side via RLS, but we filter here too for snappier UX (no
    // dropdown entries that would error on save).
    return [
      for (final c in clubs)
        if (c.isMember && c.viewerStatus == 'active')
          RouteClubChoice(id: c.row.id, name: c.row.name),
    ];
  }

  @override
  void dispose() {
    _loopRun?.end();
    _move.dispose();
    _openingFixes?.cancel();
    _searchDebounce?.cancel();
    _searchCtl.dispose();
    _searchFocus.dispose();
    _map.dispose();
    _pins.dispose();
    super.dispose();
  }

  String get _maptilerKey => dotenv.env['MAPTILER_KEY'] ?? '';

  /// Delegate to the shared `currentTileUrl` helper so the route
  /// builder honours `TILE_URL_TEMPLATE` (local Protomaps dev) the
  /// same way every other mobile map surface does — see
  /// `live_run_map.dart` for the helper, which falls back to OSM
  /// tiles when neither MAPTILER_KEY nor TILE_URL_TEMPLATE is set.
  String get _tileUrl => currentTileUrl(context);

  OsrmProfile get _osrmProfile =>
      _mode == RouteBuilderMode.road ? OsrmProfile.car : OsrmProfile.foot;

  /// Run OSRM through every waypoint + update derived fields
  /// (polyline / distance / elevation / overlap). Pure side-effect
  /// audit/accessibility — WCAG 4.1.3 (Status Messages). Pin
  /// placement / undo / clear / loop-close mutate the route silently
  /// from a screen-reader's view: the distance + waypoint count live
  /// in a `_StatusRow` that updates via `setState` without focus, so
  /// TalkBack never reads the change. `SemanticsService.announce`
  /// pushes a one-shot live-region message. Best-effort: a platform
  /// throw must not break the builder — wrap in try / catch (mirrors
  /// `run_screen._announceA11yState`).
  void _announceA11yState(String message) {
    try {
      SemanticsService.announce(message, TextDirection.ltr);
    } catch (e) {
      debugPrint('SemanticsService.announce failed: $e');
    }
  }

  /// Spoken summary of the current route after a mutation settles —
  /// "3 points, 2.40 km" / "Route cleared".
  void _announceRouteState() {
    final l10n = AppLocalizations.of(context);
    if (_waypoints.isEmpty) {
      _announceA11yState(l10n.routeBuilderRouteCleared);
      return;
    }
    final n = _waypoints.length;
    _announceA11yState(
      l10n.routeBuilderPointsSummary(n, formatDistanceForPref(_distanceM)),
    );
  }

  /// The route's points as the open points list follows them: a loop or a
  /// routing pass can land while it is up, and a row edited over the older
  /// points would put those back. Ahead of [_waypoints] while a pass is out,
  /// so an edit in the list keeps the point that pass is for.
  final ValueNotifier<List<cm.Waypoint>> _pins = ValueNotifier(const []);

  /// The points an edit of the landed point [idx] starts from: the ones being
  /// routed, unless that pass moved or removed this point.
  List<cm.Waypoint> _pointsToEdit(int idx) {
    final asked = _pins.value;
    return idx < asked.length && identical(asked[idx], _waypoints[idx])
        ? asked
        : _waypoints;
  }

  void _setPins(List<cm.Waypoint> pins) {
    final next = List.of(pins);
    _waypoints
      ..clear()
      ..addAll(next);
    _pins.value = next;
  }

  /// helper called from every mutator (_onMapTap, _undo, drag commit,
  /// snap-to-start close).
  Future<void> _rerouteThrough(List<cm.Waypoint> waypoints) async {
    _stopGenerating();
    // Any edit means the route is no longer the drawing that was scored.
    _artFidelity = null;
    _stroke.clear();
    // Bump the generation on entry; the captured snapshot is the
    // version this pass owns. Any newer pass during our awaits will
    // increment _routeGeneration, the `cancelled` gate will fire,
    // and we'll drop the result on the way back. The two branches
    // that finish without awaiting own it too, so an in-flight pass
    // or a pending server loop cannot land over them.
    final myGen = ++_routeGeneration;
    if (_effectiveStraight) {
      setState(() {
        _setPins(waypoints);
        _polyline = List<cm.Waypoint>.from(waypoints);
        _distanceM = straightLineDistance(waypoints);
        _overlapSpans = const [];
        _routing = false;
        _loopNotice = null;
        _framingLoop = false;
      });
      _announceRouteState();
      unawaited(_refreshElevation());
      return;
    }
    if (waypoints.length < 2) {
      setState(() {
        _setPins(waypoints);
        _polyline = const [];
        _distanceM = 0;
        _elevationGainM = 0;
        _overlapSpans = const [];
        _routing = false;
        _loopNotice = null;
        _framingLoop = false;
      });
      _announceRouteState();
      return;
    }
    setState(() {
      _routing = true;
      _loopNotice = null;
      _framingLoop = false;
    });
    _pins.value = List.of(waypoints);
    try {
      final routed = await fetchRouteThrough(
        waypoints,
        profile: _osrmProfile,
        fetcher: widget.osrmFetcher,
        cancelled: () => myGen != _routeGeneration,
        cache: _segmentCache,
      );
      if (!mounted) return;
      if (routed.wasCancelled) {
        // A newer pass has started — DON'T touch _polyline /
        // _distanceM / _routing. The newer pass owns those now.
        return;
      }
      setState(() {
        _setPins(waypoints);
        _polyline = routed.coordinates;
        _distanceM = routed.distanceMetres;
        _overlapSpans = detectOverlapSpans(routed.coordinates);
        _routing = false;
      });
      _announceRouteState();
      // Web-parity soft warning: per-segment routing means a
      // single unreachable waypoint falls back to a straight line
      // for that segment but the rest of the polyline stays
      // road-accurate. Surface the partial-success state so the
      // user knows to drag the bad pin.
      if (routed.hadFallbacks && routed.totalSegments > 0) {
        final failed = routed.totalSegments - routed.okSegments;
        showTopBanner(
          context,
          failed == routed.totalSegments
              ? AppLocalizations.of(context).routeBuilderRouteFailedStraightLines
              : AppLocalizations.of(context).routeBuilderSegmentsFailed(failed),
        );
      }
      unawaited(_refreshElevation());
    } catch (e) {
      debugPrint('route builder routing failed: $e');
      if (!mounted) return;
      // Don't surface stale errors from cancelled passes — only the
      // current generation owns the user-visible banner.
      if (myGen != _routeGeneration) return;
      setState(() => _routing = false);
      _pins.value = List.of(_waypoints);
      showTopBanner(
          context, AppLocalizations.of(context).routeBuilderRoutingFailed(friendlyError(AppLocalizations.of(context), e)));
    }
  }

  /// Sample the current polyline and look up open-meteo elevations.
  /// Fire-and-forget — runs after the polyline updates so the user
  /// sees the line + distance immediately and elevation fills in on
  /// the network round-trip (~300 ms). L4 best-effort: a failure just
  /// leaves the gain reading at 0.
  ///
  /// The climb belongs to one line: the last line's goes as soon as another is
  /// drawn, and an answer for a line no longer on the map is dropped. Compared
  /// by the line itself, because a routing pass that fails moves
  /// [_routeGeneration] on and leaves the line it was for.
  Future<void> _refreshElevation() async {
    if (!mounted) return;
    setState(() => _elevationGainM = 0);
    final line = _polyline;
    if (line.length < 2) return;
    final sample = sampleCoordinates(line);
    try {
      final elevations = await fetchElevations(
        sample,
        // The user is actively drawing this route (OS location granted +
        // an explicit in-app action), which is the consent for the
        // Open-Meteo elevation enrichment (audit/third-party-data-flows).
        consented: true,
        fetcher: widget.elevationFetcher,
      );
      final gain = calculateElevationGain(elevations);
      if (!mounted || !identical(line, _polyline)) return;
      setState(() => _elevationGainM = gain);
    } catch (e) {
      debugPrint('elevation fetch failed: $e');
    }
  }

  Future<void> _onMapTap(TapPosition _, LatLng latLng) async {
    _claimCamera();
    // Don't gate on `_routing` — the cancellation system in
    // `_rerouteThrough` (gen-counter + `cancelled` gate threaded
    // into fetchRouteThrough) handles overlapping passes correctly,
    // and gating the tap here would make rapid pin placement feel
    // sticky on a slow OSRM call. Still gate on `_saving` because
    // the save-dialog flow shouldn't be racing pin placements.
    if (_saving) return;
    // Before the snap is awaited, or the loop could land under this pin.
    _stopGenerating();
    _maybeNoteSnapUnavailable();
    final tapWaypoint =
        cm.Waypoint(lat: latLng.latitude, lng: latLng.longitude);

    // Drag-to-reshape: a marker is currently selected, this tap moves
    // it to the tap point + re-routes.
    if (_dragIndex != null) {
      final idx = _dragIndex!;
      _dragIndex = null;
      final moved = _effectiveStraight
          ? tapWaypoint
          : await snapToRoad(
              tapWaypoint,
              profile: _osrmProfile,
              fetcher: widget.osrmFetcher,
            );
      // Reject a drag that lands within 5 m of any OTHER existing
      // waypoint — the OSRM segment between them would be a
      // zero-length back-and-forth, distorting the polyline and
      // the distance / elevation readouts. Surface the rejection
      // so the user knows the drag didn't take and can retry.
      if (isTooCloseToOtherWaypoints(
        candidate: moved,
        existing: _pointsToEdit(idx),
        excludeIndex: idx,
      )) {
        if (!mounted) return;
        showTopBanner(
          context,
          AppLocalizations.of(context).routeBuilderTooCloseToPin,
        );
        return;
      }
      final next = List.of(_pointsToEdit(idx));
      next[idx] = moved;
      await _rerouteThrough(next);
      return;
    }

    // Snap-to-start: close the loop instead of placing a stub-end
    // waypoint right next to the start marker. Runs BEFORE the
    // close-to-existing check below — closing the loop on the
    // start is a deliberate UX affordance, not a degenerate
    // placement.
    if (shouldSnapToStart(
      tap: tapWaypoint,
      existingWaypoints: _pins.value,
    )) {
      final next = [..._pins.value, _pins.value.first];
      await _rerouteThrough(next);
      return;
    }

    final next = _effectiveStraight
        ? tapWaypoint
        : await snapToRoad(
            tapWaypoint,
            profile: _osrmProfile,
            fetcher: widget.osrmFetcher,
          );
    // Reject the placement when the new pin (post-snap) would
    // duplicate or near-duplicate an existing one. This catches:
    //   - fat-finger double-taps on the same spot
    //   - a tap visually distinct from the prior pin that
    //     `snapToRoad` pulled onto the same road segment
    // Either way the user's intended action would produce a
    // zero-length OSRM segment that breaks the polyline.
    if (isTooCloseToOtherWaypoints(
      candidate: next,
      existing: _pins.value,
    )) {
      if (!mounted) return;
      showTopBanner(
        context,
        AppLocalizations.of(context).routeBuilderPinAlreadyThere,
      );
      return;
    }
    await _rerouteThrough([..._pins.value, next]);
  }

  Future<void> _undo() async {
    if (_routing || _saving || _waypoints.isEmpty) return;
    final next = _waypoints.sublist(0, _waypoints.length - 1);
    // If the user was dragging the to-be-removed last waypoint,
    // cancel the drag — otherwise `_dragIndex` points at a stale
    // index and the status row shows "Tap to move point N" for a
    // marker that no longer exists.
    if (_dragIndex == _waypoints.length - 1) {
      setState(() => _dragIndex = null);
    }
    await _rerouteThrough(next);
  }

  /// Remove the currently-dragged waypoint and re-route through the
  /// rest. Surfaced via the trash button in the status row when a
  /// marker is "lifted" (drag mode active).
  ///
  /// Pre-fix, the only way to remove a specific interior waypoint
  /// was to Undo back to it (losing every later placement) and redo
  /// the rest of the route. With this affordance you can lift the
  /// stray waypoint and delete it in two taps without disturbing
  /// anything else.
  Future<void> _deleteSelectedWaypoint() async {
    if (_saving) return;
    final idx = _dragIndex;
    if (idx == null) return;
    setState(() => _dragIndex = null);
    final next = List.of(_pointsToEdit(idx))..removeAt(idx);
    await _rerouteThrough(next);
  }

  /// Bottom-sheet list of every waypoint — reorder via drag handle or
  /// delete per row, no map gestures needed. The pins stay the pointer
  /// path (long-press + tap-to-move needs precise pointer work); this
  /// is the accessible / precision alternative, mirroring the web
  /// builder's sidebar waypoint list.
  Future<void> _openWaypointList() async {
    if (_waypoints.isEmpty) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => WaypointListSheet(
        waypoints: List.of(_pins.value),
        landed: _pins,
        onApply: (next) {
          if (_saving) return;
          // A list edit shifts indices — a lifted pin's _dragIndex
          // would point at the wrong waypoint afterwards.
          if (_dragIndex != null) setState(() => _dragIndex = null);
          unawaited(_rerouteThrough(next));
        },
        announce: _announceA11yState,
      ),
    );
  }

  /// Generate a loop by target distance: the server generator first, with
  /// the runner's street preference, then [_loopOnDevice] whenever the server
  /// gives no loop (decisions § 3256).
  Future<void> _generateLoop() async {
    if (_routing || _saving || _generating) return;
    final centre = _map.camera.center;
    final unit = activeDistanceUnit;
    final choice = await _pickLoopDistance(unit);
    if (choice == null || !mounted) return;
    if (!isValidTargetDistance(choice.metres)) {
      showTopBanner(
          context, AppLocalizations.of(context).routeBuilderTargetTooLong);
      return;
    }
    await _buildLoop((
      centre: centre,
      metres: choice.metres,
      preference: choice.preference,
      allowedStreets: choice.allowedStreets,
    ));
  }

  /// The route on the map is not touched until a loop is ready to take its
  /// place, so a run that is stopped or fails leaves it whole. Map taps and
  /// edits stay live meanwhile, and the first of them stops the run.
  Future<void> _buildLoop(_LoopAsk ask) async {
    if (_routing || _saving || _generating) return;
    final preference = ask.preference;
    _lastLoopAsk = ask;
    final run = _LoopRun(notice: _loopNotice, framing: _framingLoop);
    setState(() {
      _loopRun = run;
      _loopNotice = null;
      _framingLoop = false;
    });
    final answer = await _askServer(ask, run);
    if (!mounted || run.isOver) return;
    final reply = answer.reply;
    final served = reply?.loop;
    if (reply != null && served != null) {
      _applyServedLoop(served);
      _showLoopNotice(_LoopNotice.ofReply(ask, reply, drawnM: served.distanceM));
      if (!run.cameraMoved) _frameLoop();
      return;
    }
    final loop = await _loopOnDevice(ask, run);
    if (!mounted || run.isOver) return;
    if (loop == null) {
      _stopGenerating();
      final failed = AppLocalizations.of(context)
          .routeBuilderLoopFailed(formatDistanceForPref(ask.metres));
      // The server's shorter quiet loop needs no road from the phone, so it
      // stays on offer, as web's `unserved` outcome does.
      if (reply?.shorterQuietLoop != null) {
        _showLoopNotice(_LoopNotice(
          failed: failed,
          shorterLoop: reply!.shorterQuietLoop,
          allowedNotFound: reply.allowedStreetsNotFound ?? const [],
          offersOtherStart: true,
          earlier: _loopNotice?.ofRoute,
        ));
        _announceA11yState(failed);
        return;
      }
      showTopBanner(context, failed);
      return;
    }
    _adoptLoop(
      pins: loop.pins,
      line: loop.line,
      distanceM: loop.distanceM,
      onRoads: !_effectiveStraight,
    );
    if (!run.cameraMoved) _frameLoop();
    if (loop.failedSegments > 0) {
      showTopBanner(
        context,
        AppLocalizations.of(context)
            .routeBuilderSegmentsFailed(loop.failedSegments),
      );
    }
    if (reply != null) {
      _showLoopNotice(_LoopNotice.ofReply(ask, reply, drawnM: loop.distanceM));
      return;
    }
    final landedGen = _routeGeneration;
    final upsell = answer.proRequired && await _routeGenAdvertised();
    if (!mounted || landedGen != _routeGeneration || _generating) return;
    if (upsell) {
      _showLoopNotice(_LoopNotice(
        proUpsell: true,
        preferenceUnused: preference != null,
      ));
    } else if (preference != null) {
      showTopBanner(context,
          AppLocalizations.of(context).routeBuilderLoopPreferenceNotApplied);
    }
  }

  /// Drops the loop on its way, its request with it, and puts back what the
  /// page said about the route from before it.
  void _stopGenerating() {
    final run = _loopRun;
    if (run == null) return;
    run.end();
    setState(() {
      _loopRun = null;
      _loopNotice = run.notice;
      _framingLoop = run.framing && !run.cameraMoved;
    });
  }

  void _cancelGenerating() {
    _stopGenerating();
    if (_waypoints.isNotEmpty) _announceRouteState();
  }

  /// Whether this deploy sells server-drawn loops, as web's
  /// `routeGenEnabled()` gate on the same upsell: a backend that answers
  /// `pro_required` for a perk the deploy does not advertise sells nothing.
  Future<bool> _routeGenAdvertised() async {
    try {
      return await (widget.routeGenAvailableFn ?? fetchRouteGenAvailable)();
    } catch (e) {
      debugPrint('route builder: route_gen capability read failed: $e');
      return false;
    }
  }

  /// The server generator, as an auxiliary layer over the on-device loop:
  /// every failure is logged and answered with a null reply, and the caller
  /// builds the loop on the phone.
  Future<({RouteGenerateReply? reply, bool proRequired})> _askServer(
      _LoopAsk ask, _LoopRun run) async {
    try {
      final reply = await (widget.routeGenerateFn ?? requestGeneratedLoop)(
        start: ask.centre,
        targetDistanceM: ask.metres,
        preference: ask.preference,
        allowedStreets: ask.preference == LoopPreference.quietStrict
            ? ask.allowedStreets
            : const [],
        cancelled: run.ended,
      );
      return (reply: reply, proRequired: false);
    } on RouteGenerateProRequired {
      return (reply: null, proRequired: true);
    } catch (e) {
      if (!run.isOver) {
        debugPrint('route builder: server loop generation failed: $e');
      }
      return (reply: null, proRequired: false);
    }
  }

  void _applyServedLoop(ServedLoop loop) {
    final anchors = selectLoopAnchors(
      polyline: loop.coordinates,
      start: loop.coordinates.first,
      close: loop.coordinates.last,
    );
    _segmentCache.clear();
    _adoptLoop(
      pins: [
        for (final p in anchors) cm.Waypoint(lat: p.latitude, lng: p.longitude),
      ],
      line: [
        for (final p in loop.coordinates)
          cm.Waypoint(lat: p.latitude, lng: p.longitude),
      ],
      distanceM: loop.distanceM,
      onRoads: true,
    );
  }

  /// A finished loop takes the route's place, and its run is over. Only a line
  /// [onRoads] is searched for stretches run twice.
  void _adoptLoop({
    required List<cm.Waypoint> pins,
    required List<cm.Waypoint> line,
    required double distanceM,
    required bool onRoads,
  }) {
    _routeGeneration++;
    _loopRun?.end();
    setState(() {
      _loopRun = null;
      _artFidelity = null;
      _stroke.clear();
      _dragIndex = null;
      _setPins(pins);
      _polyline = line;
      _distanceM = distanceM;
      _overlapSpans = onRoads ? detectOverlapSpans(line) : const [];
    });
    _announceRouteState();
    unawaited(_refreshElevation());
  }

  void _showLoopNotice(_LoopNotice notice) {
    if (!notice.hasContent) return;
    setState(() => _loopNotice = notice);
  }

  void _useShorterQuietLoop() {
    final notice = _loopNotice;
    final loop = notice?.shorterLoop;
    if (loop == null || _routing || _saving || _generating) return;
    _applyServedLoop(loop);
    setState(() {
      _loopNotice = _LoopNotice(
        servedStrict: loop,
        // Which allowed streets this loop runs along is not reported.
        allowedNotFound: notice!.allowedNotFound,
      );
    });
    _frameLoop();
  }

  /// Ask again for the longest clean loop the server found, from the start of
  /// the loop it was offered beside, whatever was asked for and cancelled since.
  void _tryLongerLoop() {
    final ask = _loopNotice?.longerLoop;
    if (ask != null) unawaited(_buildLoop(ask));
  }

  void _keepLoop() {
    final kept = _loopNotice?.kept();
    setState(() => _loopNotice = kept != null && kept.hasContent ? kept : null);
  }

  /// The loop stays on the map until the next one replaces it, and the camera
  /// is the runner's from here.
  void _tryOtherStart() {
    _claimCamera();
    setState(() => _loopNotice =
        _LoopNotice(movingStart: true, earlier: _loopNotice?.kept()));
  }

  void _showCrossing(LoopCrossing crossing) {
    _claimCamera();
    try {
      animateCameraFit(
        context,
        _map,
        _move,
        CameraFit.coordinates(
          coordinates: [crossing.point],
          padding: _clearMapInsets(),
          maxZoom: math.max(_map.camera.zoom, 17),
        ),
      );
    } catch (e) {
      debugPrint('route builder: showing a crossing failed: $e');
    }
  }

  /// The runner has put the camera where they want it: a late opening fix,
  /// the loop framing and a loop still on its way all leave it there.
  void _claimCamera() {
    _loopRun?.cameraMoved = true;
    _cameraClaimed = true;
    _framingLoop = false;
    _move.stop();
  }

  void _frameLoop() {
    _cameraClaimed = true;
    _framingLoop = true;
    // After the frame that lays out the loop's card. The card's own height
    // arrives through [ReportSize], which frames the loop again.
    WidgetsBinding.instance.addPostFrameCallback((_) => _fitLoop());
  }

  /// Frames the loop again once the frame carrying a new measure is laid out.
  void _refitLoop() {
    if (!_framingLoop) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _fitLoop());
  }

  /// Only the camera moves here, so a failure is logged and the loop stays.
  void _fitLoop() {
    if (!mounted || !_framingLoop || !_mapReady || _searchFocused) return;
    if (_polyline.length < 2) return;
    try {
      animateCameraFit(
        context,
        _map,
        _move,
        CameraFit.coordinates(
          coordinates: [
            for (final w in _polyline) LatLng(w.lat, w.lng),
            for (final w in _waypoints) LatLng(w.lat, w.lng),
          ],
          padding: _clearMapInsets(),
          maxZoom: 17,
        ),
      );
    } catch (e) {
      debugPrint('route builder: framing the loop failed: $e');
    }
  }

  /// Half a waypoint pin, and a little air round it.
  static const double _pinRoom = 18 + AppSpace.sm;

  /// What the search field, the footer with its card, the credit and the
  /// control stack leave of the map, with room for a pin at its edge.
  EdgeInsets _clearMapInsets() {
    final size = _map.camera.nonRotatedSize;
    final flat = _stackIsFlat(context);
    final insets = EdgeInsetsDirectional.fromSTEB(
      _pinRoom,
      _searchHeight + _pinRoom,
      (flat ? 0 : MapControlSeat.end + _stackStep) + _pinRoom,
      _footerHeight +
          AppSpace.sm +
          _creditHeight +
          (flat ? _stackStep : 0) +
          _pinRoom,
    ).resolve(Directionality.of(context)) +
        _mapChrome;
    // A map with no clear area left (a huge text size on a short phone)
    // shows the whole loop behind the chrome rather than a fit of nothing.
    final roomy = size.width - insets.horizontal >= 2 * _pinRoom &&
        size.height - insets.vertical >= 2 * _pinRoom;
    return roomy ? insets : const EdgeInsets.all(_pinRoom);
  }

  /// The on-device loop. Ports web's iterative
  /// bisection approach (`apps/web/src/lib/components/
  /// RouteBuilder.svelte:generateLoop`) — the previous mobile
  /// implementation was a single-shot generate-and-hope, which
  /// often produced routes 20-40 % off-target. The user reported
  /// "the generate loop logic is not good, can you copy what the
  /// web app does."
  ///
  /// Algorithm (mirrors web exactly):
  ///   1. Generate radial scaffolding from `centre` with the
  ///      default scale factor + a deterministic per-call radial
  ///      seed.
  ///   2. Route through; measure actual distance.
  ///   3. If within ±15 % of target → done.
  ///   4. Otherwise bisect the scale range and try again. Up to
  ///      4 attempts total.
  ///   5. Track the BEST attempt (closest to target) and keep
  ///      whichever ended closest — OSRM's response is non-
  ///      monotonic in twisty grids and the final attempt isn't
  ///      always the best.
  ///
  /// Nothing is drawn here: the caller draws the loop that comes back. Null
  /// when no attempt found a road, or [run] is over.
  Future<_DeviceLoop?> _loopOnDevice(_LoopAsk ask, _LoopRun run) async {
    final picked = ask.metres;
    // Per-call deterministic radial seed so subsequent iterations
    // all share the same starting orientation — bisecting scale
    // with a re-randomised pattern would chase noise.
    final radialSeed =
        DateTime.now().millisecondsSinceEpoch / 1000 % 6.28;
    var scaleFactor = kDefaultScaleFactor;
    var scaleRange = initScaleRange();
    const maxAttempts = 4;

    _DeviceLoop? best;
    var bestDelta = double.infinity;

    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final seeds = generateLoopWaypoints(
        start: ask.centre,
        targetDistanceMetres: picked,
        scaleFactor: scaleFactor,
        radialSeedRad: radialSeed,
      );
      final pins = [
        for (final p in seeds) cm.Waypoint(lat: p.latitude, lng: p.longitude),
      ];
      final loop = await _routeDeviceLoop(pins, run);
      if (loop == null || loop.distanceM <= 0) break;
      final actual = loop.distanceM;
      final delta = (picked - actual).abs();
      if (delta < bestDelta) {
        bestDelta = delta;
        best = loop;
      }
      if (isWithinAcceptBand(
        targetDistanceMetres: picked,
        actualDistanceMetres: actual,
      )) {
        break;
      }
      final advised = bisectScale(
        range: scaleRange,
        currentScale: scaleFactor,
        targetDistanceMetres: picked,
        actualDistanceMetres: actual,
      );
      scaleFactor = advised.scale;
      scaleRange = advised.range;
    }
    return run.isOver ? null : best;
  }

  Future<_DeviceLoop?> _routeDeviceLoop(
      List<cm.Waypoint> pins, _LoopRun run) async {
    if (_effectiveStraight) {
      return (
        pins: pins,
        line: pins,
        distanceM: straightLineDistance(pins),
        failedSegments: 0,
      );
    }
    try {
      final routed = await fetchRouteThrough(
        pins,
        profile: _osrmProfile,
        fetcher: widget.osrmFetcher,
        cancelled: () => run.isOver,
        cache: _segmentCache,
      );
      // Straight lines between points the runner never placed are no route.
      if (routed.wasCancelled || routed.okSegments == 0) return null;
      return (
        pins: pins,
        line: routed.coordinates,
        distanceM: routed.distanceMetres,
        failedSegments: routed.totalSegments - routed.okSegments,
      );
    } catch (e) {
      debugPrint('route builder: routing a loop on the phone failed: $e');
      return null;
    }
  }

  /// Prompt the user for a target distance. Returns metres, or null
  /// if cancelled. The unit picker renders in the user's preferred
  /// unit (km / mi) and converts to metres on confirm.
  Future<_LoopChoice?> _pickLoopDistance(DistanceUnit unit) async {
    // Delegated to a StatefulWidget so the TextEditingController is
    // owned by a state object — its lifecycle is framework-managed
    // (init in initState, freed in dispose). Pre-fix the controller
    // was constructed inline in the dialog builder and disposed
    // manually AFTER `await showDialog` returned; that ordering
    // tripped Flutter's `_dependents.isEmpty` assertion when the
    // user tapped Generate (the controller still had a dangling
    // listener from the popped TextField's deferred disposal).
    return showDialog<_LoopChoice>(
      context: context,
      builder: (ctx) => _GenerateLoopDialog(unit: unit, last: _lastLoopAsk),
    );
  }

  Future<void> _clear() async {
    if (_routing || _saving) return;
    // Confirm before discarding a route the user has actually started — Undo
    // only steps back one waypoint, so a stray Clear tap is total work loss.
    if (_waypoints.length >= 2) {
      final l = AppLocalizations.of(context);
      final ok = await confirmDestructive(
        context,
        title: l.routeBuilderClearConfirmTitle,
        body: l.routeBuilderClearConfirmBody,
        confirmLabel: l.routeBuilderClear,
        cancelLabel: l.routeBuilderCancel,
      );
      if (!ok) return;
    }
    if (!mounted) return;
    _stopGenerating();
    _segmentCache.clear();
    _routeGeneration++;
    setState(() {
      _artFidelity = null;
      _loopNotice = null;
      _framingLoop = false;
      _stroke.clear();
      _setPins(const []);
      _polyline = const [];
      _distanceM = 0;
      _elevationGainM = 0;
      _overlapSpans = const [];
      _dragIndex = null;
    });
  }

  Future<void> _save() async {
    if (_polyline.length < 2) {
      showTopBanner(
          context, AppLocalizations.of(context).routeBuilderSaveNeedTwo);
      return;
    }
    if (widget.routeStore.isErased(_openedBy)) return _closeForItsOwner();
    final forOwner = _anotherSignedIn;
    final result = await showDialog<SaveDialogResult>(
      context: context,
      builder: (_) => SaveRouteDialog(
        clubChoices: forOwner ? const [] : _clubChoices ?? const [],
        loadClubs: forOwner || _clubChoices != null ? null : _readClubs,
        initialClubId: widget.initialClubId,
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _saving = true);
    final store = widget.routeStore;
    final owner = _drawnBy;
    // Who may see the route is its owner's to say, not the next account's.
    final chosenByOwner = !forOwner && !_anotherSignedIn;
    final route = cm.Route(
      id: const Uuid().v4(),
      // Stamp the owner's id when there is one so route-detail
      // / share / kudos surfaces that branch on owner-vs-viewer can
      // recognise the freshly-built route as "mine" before the cloud
      // round-trip stamps it server-side. Falls back to '' for
      // signed-out builds (the route still saves locally; the detail
      // screen's empty-ownerId branch picks it up).
      userId: owner ?? widget.apiClient.userId ?? '',
      name: result.name,
      waypoints: _polyline,
      distanceMetres: _distanceM,
      elevationGainMetres: _elevationGainM,
      isPublic: chosenByOwner && result.isPublic,
      surface: _surfaceFor(_mode),
      description: result.description,
      clubId: chosenByOwner ? result.clubId : null,
    );
    // Local-first save. The route lands on disk (unsynced) BEFORE we
    // attempt the cloud push, so a signed-out / offline / Supabase-
    // init-failed state can never lose the route the user just spent
    // a few minutes building. SyncService drains unsynced routes on
    // the next connectivity flap / app foreground / manual Sync chip.
    final bool kept;
    try {
      kept = await store.saveMade(route, owner: owner);
    } catch (e) {
      debugPrint('route builder: route not saved: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      showTopBanner(
        context,
        AppLocalizations.of(context).runDetailRouteSaveFailed(route.name),
      );
      return;
    }
    if (!kept || store.account != owner) return _closeForItsOwner();

    final cloudSave = widget.saveRouteFn ?? widget.apiClient.saveRoute;
    try {
      await cloudSave(route);
      await store.markRoutesPushed([route], owner);
      if (!mounted) return;
      if (store.account != owner) return _closeForItsOwner();
      Navigator.of(context).pop<cm.Route>(route);
    } catch (e) {
      // Local copy is already on disk — surface a non-blocking note
      // so the user knows it'll sync later, then proceed as if the
      // save succeeded. Beats yelling about a sign-in / network
      // issue at someone who just wants to capture the route they
      // built.
      if (!mounted) return;
      if (store.account != owner) return _closeForItsOwner();
      showTopBanner(
        context,
        AppLocalizations.of(context)
            .routeBuilderSavedLocally(formatSaveRouteError(e, context)),
      );
      Navigator.of(context).pop<cm.Route>(route);
    }
  }

  /// The route is saved for an account that is not signed in, or not at all
  /// because that account was deleted (decisions § 3501), so nothing is
  /// handed back: the page underneath would show it, or put it on a run.
  void _closeForItsOwner() {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    showTopBanner(
        context,
        widget.routeStore.isErased(_openedBy)
            ? l10n.routeNotKeptAccountDeleted
            : l10n.routeSavedForItsAccount);
    Navigator.of(context).pop<cm.Route>();
  }

  /// The opening camera when the caller names no centre: the start of the
  /// runner's most recent route, else the whole world (the same fallback
  /// web's `RouteBuilder.svelte` uses). Never a fixed city: the builder
  /// opened on London for everyone, and Generate loop, which builds around
  /// the camera centre, then built the loop there.
  ({LatLng centre, double zoom}) _openingCamera() {
    final given = widget.initialCenter;
    if (given != null) return (centre: given, zoom: 14);
    try {
      cm.Route? latest;
      for (final r in widget.routeStore.routes) {
        if (r.waypoints.isEmpty) continue;
        final at = r.createdAt;
        if (latest == null ||
            (at != null &&
                (latest.createdAt == null || at.isAfter(latest.createdAt!)))) {
          latest = r;
        }
      }
      if (latest != null) {
        final w = latest.waypoints.first;
        return (centre: LatLng(w.lat, w.lng), zoom: 14);
      }
    } catch (e) {
      debugPrint('route builder: no recent route to open on: $e');
    }
    return (centre: const LatLng(20, 0), zoom: 2);
  }

  /// Follows the quiet on-open fixes (last known, then fresh) until the
  /// runner takes the camera. Never prompts: the Locate button is the place
  /// that asks.
  void _centreOnRunner() {
    try {
      final fixes = (widget.initialFixesFn ?? quietPositionFixes)();
      _openingFixes = fixes.listen(
        (pos) {
          if (!mounted || _cameraClaimed) return;
          final fix = LatLng(pos.latitude, pos.longitude);
          if (_mapReady) {
            _map.move(fix, 15);
          } else {
            _pendingFix = fix;
          }
        },
        onError: (Object e) =>
            debugPrint('route builder opening fix failed: $e'),
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint('route builder opening fix unavailable: $e');
    }
  }

  void _onMapReady() {
    _mapReady = true;
    final fix = _pendingFix;
    _pendingFix = null;
    if (fix != null && !_cameraClaimed) _map.move(fix, 15);
  }

  Future<void> _locate() async {
    if (_saving) return;
    _claimCamera();
    try {
      final pos = widget.locateFn != null
          ? await widget.locateFn!()
          : await locateForBrowse();
      if (!mounted) return;
      final at = LatLng(pos.latitude, pos.longitude);
      setState(() {
        _readerPlace = at;
        _locateProblem = null;
      });
      // Never out: a closer view keeps its zoom, as Explore's locate does.
      _map.move(at, math.max(_map.camera.zoom, 15));
    } catch (e) {
      debugPrint('route builder location unavailable: $e');
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      setState(() => _locateProblem = LocateProblem.from(l10n, e));
    }
  }

  /// The control stack's zoom pair, the same round buttons as Explore's.
  void _zoomBy(double delta) {
    if (!_mapReady) return;
    _claimCamera();
    final camera = _map.camera;
    _map.move(camera.center, mapZoomStep(camera, delta));
  }

  Future<void> _onSearchChanged(String query) async {
    _searchDebounce?.cancel();
    if (query.trim().length < 2) {
      setState(() {
        _searchResults = const [];
        _searchUnavailable = false;
        _searchOpen = false;
      });
      return;
    }
    _searchDebounce =
        Timer(const Duration(milliseconds: 300), () => _runPlaceSearch(query));
  }

  Future<void> _runPlaceSearch(String query) async {
    final outcome = await searchPlaces(
      query,
      apiKey: _maptilerKey,
      fetcher: widget.geocodingFetcher,
    );
    // The field was cleared, or a place picked, while this was out.
    if (!mounted || _searchCtl.text != query) return;
    setState(() {
      _searchResults = outcome.results;
      _searchUnavailable = outcome.isUnavailable;
      // Open on an empty result set too: a provider that matched nothing
      // must say so rather than leave the runner staring at a map that
      // did not react.
      _searchOpen = true;
    });
  }

  void _onMapSize(Size size) {
    if (!mounted || size.height == _mapHeight) return;
    setState(() => _mapHeight = size.height);
    _refitLoop();
  }

  void _onSearchResultTap(PlaceResult result) {
    _claimCamera();
    _map.move(LatLng(result.lat, result.lng), 15);
    FocusManager.instance.primaryFocus?.unfocus();
    _searchCtl.clear();
    setState(() {
      _searchResults = const [];
      _searchUnavailable = false;
      _searchOpen = false;
    });
  }

  void _toggleDragOn(int index) {
    if (_saving) return;
    setState(() => _dragIndex = _dragIndex == index ? null : index);
  }

  /// Tap on a marker while a different marker is in drag mode →
  /// move the dragged marker to that marker's exact position.
  /// Skips the 5 m dedupe (the user deliberately chose to place the
  /// dragged marker on top of the tapped one — it's explicit
  /// intent, not a fat-finger accident).
  Future<void> _placeOverMarker(int tappedIndex) async {
    if (_saving) return;
    final draggedIdx = _dragIndex;
    if (draggedIdx == null || draggedIdx == tappedIndex) return;
    // Snapshot the tapped marker's position BEFORE clearing the
    // drag index, then build the new waypoints list with the
    // dragged marker relocated. The 5 m dedupe is intentionally
    // skipped — see method kdoc.
    final target = _waypoints[tappedIndex];
    setState(() => _dragIndex = null);
    final next = List<cm.Waypoint>.from(_waypoints);
    next[draggedIdx] = target;
    await _rerouteThrough(next);
  }

  void _toggleDrawing() {
    setState(() {
      _drawing = !_drawing;
      _dragIndex = null;
    });
  }

  void _onStrokeStart(DragStartDetails d) {
    if (_routing || _saving) return;
    _stopGenerating();
    _claimCamera();
    setState(() {
      _stroke
        ..clear()
        ..add(_map.camera.screenOffsetToLatLng(d.localPosition));
      _lastStrokeOffset = d.localPosition;
    });
  }

  void _onStrokeUpdate(DragUpdateDetails d) {
    final last = _lastStrokeOffset;
    if (last == null) return;
    // A slow drag would otherwise pile up a point per frame.
    if ((d.localPosition - last).distance < 3) return;
    setState(() {
      _stroke.add(_map.camera.screenOffsetToLatLng(d.localPosition));
      _lastStrokeOffset = d.localPosition;
    });
  }

  void _onStrokeEnd(DragEndDetails _) {
    if (_lastStrokeOffset == null) return;
    _lastStrokeOffset = null;
    unawaited(matchDrawing([
      for (final p in _stroke) [p.longitude, p.latitude],
    ]));
  }

  /// Match a drawn stroke (`[lng, lat]` points) to roads and paths, and
  /// adopt it as the route only when it stays close to the drawing. The
  /// drawing stays on the map either way so the runner can compare it with
  /// what the roads allow. Mirrors web's `matchDrawing` in
  /// `RouteBuilder.svelte`.
  @visibleForTesting
  Future<void> matchDrawing(List<List<double>> raw) async {
    final l10n = AppLocalizations.of(context);
    final prepared = prepareStroke(raw);
    if (!prepared.ok) {
      showTopBanner(context, switch (prepared.rejection!) {
        StrokeRejection.tooShort => l10n.routeBuilderDrawTooShort,
        StrokeRejection.tooLong => l10n.routeBuilderDrawTooLong,
        StrokeRejection.tooComplex => l10n.routeBuilderDrawTooComplex,
      });
      return;
    }
    if (!_snapAvailable) {
      showTopBanner(context, l10n.routeBuilderDrawUnavailable);
      return;
    }
    _stopGenerating();
    final myGen = ++_routeGeneration;
    final profile = _osrmProfile;
    setState(() {
      _routing = true;
      _loopNotice = null;
      _framingLoop = false;
      _artFidelity = null;
      _dragIndex = null;
      _setPins(const []);
      _polyline = const [];
      _distanceM = 0;
      _elevationGainM = 0;
      _overlapSpans = const [];
    });
    try {
      final parts = <List<List<double>>>[];
      for (final batch in planRouteBatches(prepared.points.length)) {
        final result = await fetchRouteArtBatch(
          prepared.points.sublist(batch.start, batch.end + 1),
          profile: profile,
          fetcher: widget.osrmFetcher,
          cancelled: () => myGen != _routeGeneration,
        );
        if (!mounted || myGen != _routeGeneration) return;
        if (!result.ok) {
          setState(() => _routing = false);
          showTopBanner(
            context,
            result.failure == RouteArtBatchFailure.noRoads
                ? l10n.routeBuilderDrawNoRoads
                : l10n.routeBuilderDrawUnavailable,
          );
          return;
        }
        parts.add(result.line);
      }
      final matched = stitchPolylines(parts);
      final fidelity = drawingFidelity(prepared.points, matched);
      if (fidelity == null || fidelity.score < kRouteArtMinScore) {
        setState(() {
          _routing = false;
          _artFidelity = fidelity;
        });
        showTopBanner(
          context,
          l10n.routeBuilderDrawPoorMatch(fidelity?.score ?? 0),
        );
        return;
      }
      final anchors = artAnchorIndices(matched);
      final pins = [
        for (final i in anchors) cm.Waypoint(lat: matched[i][1], lng: matched[i][0]),
      ];
      // Seed the cache with the matched pieces between pins, so dragging one
      // pin re-routes only its two neighbouring pieces and the rest of the
      // drawing survives.
      final slices = sliceAtAnchors(matched, anchors);
      for (var j = 0; j < slices.length; j++) {
        _segmentCache.seed(
          pins[j],
          pins[j + 1],
          profile,
          [for (final p in slices[j]) cm.Waypoint(lat: p[1], lng: p[0])],
          polylineLengthM(slices[j]),
        );
      }
      final line = [
        for (final p in matched) cm.Waypoint(lat: p[1], lng: p[0]),
      ];
      setState(() {
        _setPins(pins);
        _polyline = line;
        _distanceM = polylineLengthM(matched);
        _overlapSpans = detectOverlapSpans(line);
        _routing = false;
        _artFidelity = fidelity;
      });
      _announceA11yState(l10n.routeBuilderDrawMatch(fidelity.score));
      unawaited(_refreshElevation());
    } catch (e) {
      debugPrint('route builder drawing match failed: $e');
      if (!mounted || myGen != _routeGeneration) return;
      setState(() => _routing = false);
      showTopBanner(context, l10n.routeBuilderDrawUnavailable);
    }
  }

  void _onModeChanged(RouteBuilderMode mode) {
    final stops = _generating;
    if (stops && mode == _mode) return;
    _stopGenerating();
    setState(() => _mode = mode);
    // The polyline's shape depends on the OSRM profile, so a placed route
    // re-routes through its existing waypoints.
    if (_pins.value.length >= 2) {
      unawaited(_rerouteThrough(List.of(_pins.value)));
    }
    if (!stops) return;
    showTopBanner(
        context, AppLocalizations.of(context).routeBuilderGenerateStopped);
  }

  /// One round button and its gap in the control stack.
  static const double _stackStep = 48 + AppSpace.sm;

  static bool _heldSideways(BuildContext context) {
    final view = MediaQuery.sizeOf(context);
    return view.height < 480 && view.width >= 480;
  }

  /// The notice's height at most: two fifths of the map, and less where that
  /// would push the round buttons up under the search field. Never under
  /// 56 dp, which leaves the buttons clear of the bar on a 320 dp high screen.
  double _noticeRoom(BuildContext context, {required bool withModes}) {
    final modes = withModes ? _modesHeight : 0.0;
    final above = _heldSideways(context)
        ? math.max(_searchHeight, modes + MapControlSeat.gap)
        : _searchHeight + _stackStep + modes;
    final left = _mapHeight - above - _creditHeight - 2 * AppSpace.sm;
    return math.max(56, math.min(_mapHeight * 0.4, left));
  }

  /// The height of one line of a notice's choices, its tap target included.
  static double _choiceHeight(BuildContext context) => math.max(
      kMinInteractiveDimension,
      MediaQuery.textScalerOf(context).scale(20) + 2 * AppSpace.sm);

  /// Whether an upright map is too short for a line of a notice and one of its
  /// choices, about 88 dp at ordinary text, over the mode selector. The
  /// selector then waits until the notice, which carries its own close button,
  /// is answered or put away.
  bool _noticeTakesModes(BuildContext context) =>
      !_heldSideways(context) &&
      (_loopNotice?.offersOtherStart ?? false) &&
      _noticeRoom(context, withModes: true) <
          MediaQuery.textScalerOf(context).scale(88);

  /// Whether a map held sideways is too short for a notice's first choice
  /// under the search field and the mode selector. Both then wait until the
  /// notice is answered or closed, and leave it all but the round buttons.
  bool _noticeTakesTop(BuildContext context) {
    final notice = _loopNotice;
    if (notice == null || !notice.asks) return false;
    if (!_heldSideways(context) || _searchFocused || _searchOpen) return false;
    final above = math.max(_searchHeight, _modesHeight + MapControlSeat.gap);
    return _mapHeight - above - _creditHeight - 2 * AppSpace.sm <
        _choiceHeight(context) + 2 * AppSpace.xs;
  }

  /// The notice's height at most while [_noticeTakesTop].
  double _noticeRoomAlone(BuildContext context) => math.max(
      56,
      math.min(
          math.max(_mapHeight * 0.4, _choiceHeight(context) + 2 * AppSpace.xs),
          _mapHeight - _stackStep - _creditHeight - AppSpace.sm - AppSpace.xs));

  /// Whether a phone held sideways has no height for the mode selector under
  /// the search field (large text on a short screen). The field then shuts to
  /// its icon beside the selector, and opens over its place once it is used.
  bool _searchMeetsModes(BuildContext context) =>
      _heldSideways(context) &&
      _searchHeight +
              _modesHeight +
              _footerHeight +
              MapControlSeat.gap +
              _creditHeight >
          _mapHeight;

  static const double _savePadding = 12;

  /// The theme's 14 dp over and under leave 28 of the bar's 56 for the word,
  /// which cut it from 1.5x text up.
  static const ButtonStyle _saveStyle = ButtonStyle(
    minimumSize: WidgetStatePropertyAll(Size(64, kMinInteractiveDimension)),
    padding: WidgetStatePropertyAll(EdgeInsets.symmetric(
        horizontal: _savePadding, vertical: AppSpace.xs)),
  );

  /// Whether the bar holds [label] whole beside the back button and [icons]
  /// icon buttons, with enough left for the page's name to be drawn, and so
  /// read out, however short it is cut.
  bool _saveFits(String label, int icons) {
    final button =
        math.max(64.0, _textButtonWidth(context, label) + 2 * _savePadding);
    final title = 2 * NavigationToolbar.kMiddleSpacing + AppSpace.lg;
    return kToolbarHeight + icons * kMinInteractiveDimension + button + title <=
        MediaQuery.sizeOf(context).width;
  }

  bool _stackIsFlat(BuildContext context) =>
      _heldSideways(context) ||
      _mapHeight <
          4 * _stackStep + _footerHeight + AppSpace.sm + _creditHeight;

  /// The control stack, laid [flat] as one row on a map too short for the
  /// column, whose top buttons ran up under the app bar. [lead] shares that
  /// row on a phone held sideways, where a second row under it would meet
  /// the search field.
  List<Widget> _stack(
    List<Widget> buttons, {
    required bool flat,
    Widget? lead,
  }) =>
      !flat
          ? buttons
          : [
              Row(
                mainAxisSize: lead == null ? MainAxisSize.min : MainAxisSize.max,
                crossAxisAlignment: CrossAxisAlignment.end,
                spacing: AppSpace.sm,
                children: [
                  if (lead != null)
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        heightFactor: 1,
                        child: lead,
                      ),
                    ),
                  ...buttons,
                ],
              ),
            ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final darkBasemap = currentBasemapIsDark(context);
    final sideways = _heldSideways(context);
    final flat = _stackIsFlat(context);
    // The selector hides while the search field has focus: the keyboard
    // leaves the map little height, and the results need it.
    final tight = _searchMeetsModes(context);
    final noticeAlone = _noticeTakesTop(context);
    final modes = _searchFocused ||
            (tight && _searchCtl.text.isNotEmpty) ||
            noticeAlone ||
            _noticeTakesModes(context)
        ? null
        : ReportSize(
            onSize: (size) {
              if (!mounted || size.height == _modesHeight) return;
              setState(() => _modesHeight = size.height);
            },
            child: _ModeToggle(
              mode: _mode,
              onChanged: _routing || _saving ? null : _onModeChanged,
            ),
          );
    final shutSearch = tight && modes != null;
    final noticeRoom = noticeAlone
        ? _noticeRoomAlone(context)
        : _noticeRoom(context, withModes: modes != null);
    final searchHeight = _searchHeight - 2 * AppSpace.sm;
    final waypointLatLngs = [
      for (final w in _waypoints) LatLng(w.lat, w.lng),
    ];
    final polylineLatLngs = [
      for (final w in _polyline) LatLng(w.lat, w.lng),
    ];
    final overlapLatLngs = _polyline.length >= 2
        ? overlapLatLngsFor(_polyline, _overlapSpans)
        : const <List<LatLng>>[];

    final canUndo = _waypoints.isNotEmpty && !_routing && !_saving;
    final canClear = _waypoints.isNotEmpty && !_routing && !_saving;
    final canGenerate = !_routing && !_saving && !_generating;
    final canSave = _polyline.length >= 2 && canGenerate;
    // The list stays usable while routing — _rerouteThrough's
    // generation counter cancels a stale in-flight pass, same as
    // placing another pin mid-route.
    final canListPoints = _waypoints.isNotEmpty && !_saving;
    final barIcons = _saveFits(l10n.routeBuilderSave, 2) ? 2 : 1;
    final scaffold = MapFirstPage(
      appBar: AppBar(
        title: MapBarTitle(l10n.addRunBuildRoute),
        // Ordered by how often a builder reaches for them, so Undo is the one
        // icon that keeps a slot and the rest fold into the overflow, which
        // leaves the page's name its room on a 360 dp phone.
        actions: [
          AppBarActions(
            maxVisible: barIcons,
            actions: [
              AppBarAction(
                icon: const Icon(Icons.undo),
                label: l10n.routeBuilderUndo,
                onPressed: canUndo ? _undo : null,
              ),
              AppBarAction(
                icon: const Icon(Icons.all_inclusive),
                label: l10n.routeBuilderGenerateLoop,
                description: l10n.routeBuilderGenerateLoopDescription,
                onPressed: canGenerate ? _generateLoop : null,
              ),
              AppBarAction(
                icon: const Icon(Icons.format_list_numbered),
                label: l10n.routeBuilderPointList,
                description: l10n.routeBuilderPointListDescription,
                onPressed: canListPoints ? _openWaypointList : null,
              ),
              AppBarAction(
                icon: const Icon(Icons.delete_outline),
                label: l10n.routeBuilderClear,
                onPressed: canClear ? _clear : null,
                destructive: true,
              ),
            ],
          ),
          TextButton(
            style: _saveStyle,
            onPressed: canSave ? _save : null,
            child: !_saving
                ? Text(l10n.routeBuilderSave)
                : _saveFits(l10n.routeBuilderSaving, barIcons)
                    ? Text(l10n.routeBuilderSaving)
                    : SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          semanticsLabel: l10n.routeBuilderSaving,
                        ),
                      ),
          ),
        ],
      ),
      // Draw mode takes the drag gestures off the map: one finger draws, and
      // turning the mode off brings panning back.
      map: Stack(
        fit: StackFit.expand,
        children: [
          Builder(builder: (context) {
            _mapChrome = MapChromeInsets.of(context);
            return ReportSize(
                onSize: _onMapSize, child: const SizedBox.expand());
          }),
          FlutterMap(
            mapController: _map,
            options: MapOptions(
              backgroundColor: basemapVoidColour(darkBasemap: darkBasemap),
              initialCenter: _opening.centre,
              initialZoom: _opening.zoom,
              minZoom: 3,
              maxZoom: 22,
              // North-up: the control stack has no compass.
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
              onTap: _onMapTap,
              onMapReady: _onMapReady,
              onPositionChanged: (_, hasGesture) {
                if (hasGesture) _claimCamera();
              },
            ),
            children: [
              basemapTileLayer(
                urlTemplate: _tileUrl,
                maxNativeZoom: 19,
                maxZoom: 22,
              ),
              if (_stroke.length >= 2)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: List.of(_stroke),
                      strokeWidth: 3,
                      color: theme.colorScheme.tertiary,
                      pattern: StrokePattern.dashed(segments: const [8, 6]),
                    ),
                  ],
                ),
              if (polylineLatLngs.length >= 2)
                PolylineLayer(
                  key: const ValueKey('builder-draft-line'),
                  polylines: solidMapLine(
                    polylineLatLngs,
                    mapDraftLine(darkBasemap: darkBasemap),
                  ),
                ),
              if (overlapLatLngs.isNotEmpty)
                PolylineLayer(
                  key: const ValueKey('builder-overlap-line'),
                  polylines: [
                    for (final span in overlapLatLngs)
                      if (span.length >= 2)
                        ...solidMapLine(
                          span,
                          mapOverlapLine(darkBasemap: darkBasemap),
                        ),
                  ],
                ),
              // Waypoint pins. Long-press toggles drag mode for that
              // waypoint; the next map tap moves it.
              if (waypointLatLngs.isNotEmpty)
                MarkerLayer(
                  markers: [
                    for (var i = 0; i < waypointLatLngs.length; i++)
                      Marker(
                        point: waypointLatLngs[i],
                        // Bigger marker hit-box + tap-area for the
                        // marker that's currently being dragged —
                        // makes it obvious where the "lifted" pin is
                        // and easier to tap to drop / cancel.
                        width: _dragIndex == i ? 56 : 36,
                        height: _dragIndex == i ? 56 : 36,
                        child: GestureDetector(
                          // Long-press = pick up this marker (or drop
                          // it if it's already picked up).
                          onLongPress: () => _toggleDragOn(i),
                          // Tap behaviour depends on drag state:
                          //   - no drag active → no-op (clean map
                          //     gestures stay in charge)
                          //   - this marker is dragged → tap drops it
                          //     (cancel-drag affordance)
                          //   - a DIFFERENT marker is dragged → tap
                          //     places the dragged marker at this
                          //     marker's exact position ("place over
                          //     another marker" — the user's
                          //     described intent)
                          onTap: _dragIndex == null
                              ? null
                              : _dragIndex == i
                                  ? () => _toggleDragOn(i)
                                  : () => _placeOverMarker(i),
                          child: _WaypointPin(
                            index: i,
                            total: waypointLatLngs.length,
                            isStart: i == 0,
                            isEnd: i == waypointLatLngs.length - 1 && i > 0,
                            isDragging: _dragIndex == i,
                            pulseStart: i == 0 &&
                                _waypoints.length >= 3 &&
                                _dragIndex == null,
                          ),
                        ),
                      ),
                  ],
                ),
              if (_loopNotice?.servedStrict?.crossings case final crossings?
                  when crossings.isNotEmpty)
                MarkerLayer(
                  key: const ValueKey('builder-crossings'),
                  markers: [
                    for (final c in crossings)
                      Marker(
                        point: c.point,
                        width: 44,
                        height: 44,
                        // Stands on its point, so a pin there stays in reach.
                        alignment: Alignment.topCenter,
                        // A picked-up pin can be put down on a crossing.
                        child: IgnorePointer(
                          ignoring: _dragIndex != null,
                          child: _CrossingMarker(crossing: c),
                        ),
                      ),
                  ],
                ),
              if (_readerPlace case final me?)
                MarkerLayer(
                  markers: [
                    Marker(
                      point: me,
                      width: 24,
                      height: 24,
                      child: IgnorePointer(
                        child: Semantics(
                          label: l10n.exploreYourPlace,
                          excludeSemantics: true,
                          child: const ReaderPlaceDot(
                              key: ValueKey('route-builder-reader-place')),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          if (_drawing)
            Positioned.fill(
              child: GestureDetector(
                key: const Key('route-builder-draw-surface'),
                behavior: HitTestBehavior.opaque,
                onPanStart: _onStrokeStart,
                onPanUpdate: _onStrokeUpdate,
                onPanEnd: _onStrokeEnd,
              ),
            ),
        ],
      ),
      overlays: [
        ConstrainedBox(
          // Never less than the field and one result, whatever the keyboard
          // leaves of the map.
          constraints: BoxConstraints(maxHeight: math.max(_mapHeight, 160)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!noticeAlone)
                ReportSize(
                  onSize: (size) {
                    if (!mounted || size.height == _searchHeight) return;
                    setState(() => _searchHeight = size.height);
                    _refitLoop();
                  },
                  child: LayoutBuilder(
                    builder: (context, room) => Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(
                          AppInsets.gutter,
                          AppSpace.sm,
                          // Clear of the control stack, so a short map never puts
                          // a button under the field. Upright, a flat stack is
                          // short enough to stay below it.
                          shutSearch
                              ? math.max(
                                  0,
                                  room.maxWidth -
                                      AppInsets.gutter -
                                      searchHeight)
                              : AppInsets.gutter +
                                  _stackStep * (sideways ? 4 : flat ? 0 : 1),
                          AppSpace.sm),
                      child: _PlaceSearchBar(
                        controller: _searchCtl,
                        focusNode: _searchFocus,
                        onChanged: _onSearchChanged,
                      ),
                    ),
                  ),
                ),
              if (_searchOpen)
                Flexible(
                  child: Material(
                    elevation: 4,
                    child: PlaceSearchPanel(
                      results: _searchResults,
                      unavailable: _searchUnavailable,
                      onSelect: _onSearchResultTap,
                      onRetry: () => _runPlaceSearch(_searchCtl.text),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
      footer: ReportSize(
        onSize: (size) {
          if (!mounted || size.height == _footerHeight) return;
          setState(() => _footerHeight = size.height);
          _refitLoop();
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_drawing || _artFidelity != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _DrawStatusCard(
                  drawing: _drawing,
                  fidelity: _artFidelity,
                ),
              ),
            if (_loopNotice case final notice?)
              Padding(
                padding: EdgeInsets.only(
                    bottom: modes != null && !sideways ? 8 : 0),
                child: ConstrainedBox(
                  // A long list or a large text size scrolls inside the card,
                  // so the map above always has room for the whole loop.
                  constraints: BoxConstraints(maxHeight: noticeRoom),
                  child: _LoopNoticeCard(
                    notice: notice,
                    short: noticeRoom <
                        2 * _choiceHeight(context) +
                            AppInsets.cardDense.vertical,
                    closes: notice.offersOtherStart || noticeAlone,
                    onUseShorterLoop: _useShorterQuietLoop,
                    onTryLonger: _tryLongerLoop,
                    onKeep: _keepLoop,
                    onTryOtherStart: _tryOtherStart,
                    onGenerate: canGenerate ? _generateLoop : null,
                    onShowCrossing: _showCrossing,
                  ),
                ),
              ),
            if (modes != null && !sideways)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: modes,
              ),
          ],
        ),
      ),
      controls: _stack(
          flat: flat,
          lead: !sideways || modes == null
              ? null
              : Padding(
                  padding: EdgeInsetsDirectional.only(
                      start: shutSearch ? searchHeight + AppSpace.sm : 0),
                  child: modes,
                ),
          [
        MapRoundButton(
          key: const Key('route-builder-draw-toggle'),
          label: l10n.routeBuilderDrawShape,
          selected: _drawing,
          icon: Icons.gesture,
          selectedIcon: Icons.edit_off,
          enabled: !_routing && !_saving,
          onPressed: _toggleDrawing,
        ),
        MapRoundButton(
          key: const ValueKey('route-builder-locate'),
          icon: Icons.my_location,
          label: l10n.heatmapLocateMe,
          showsProgress: true,
          onPressed: _locate,
        ),
        MapRoundButton(
          key: const ValueKey('route-builder-zoom-in'),
          icon: Icons.add,
          label: l10n.exploreMapZoomIn,
          onPressed: () => _zoomBy(1),
        ),
        MapRoundButton(
          key: const ValueKey('route-builder-zoom-out'),
          icon: Icons.remove,
          label: l10n.exploreMapZoomOut,
          onPressed: () => _zoomBy(-1),
        ),
      ]),
      attribution: ReportSize(
        onSize: (size) {
          if (!mounted || size.height == _creditHeight) return;
          setState(() => _creditHeight = size.height);
          _refitLoop();
        },
        child: MapAttribution(darkBasemap: darkBasemap),
      ),
      // Under the map, never over it: the distance and climb, the hint for
      // the next tap and a picked point's actions (rule 3, issue #1631).
      panel: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // In the status line's place, and no taller than it, so the map's
          // own controls stay where they were.
          if (_generating)
            Padding(
              padding:
                  const EdgeInsetsDirectional.only(end: AppInsets.gutter),
              child: Row(
                spacing: AppSpace.md,
                children: [
                  Expanded(
                    child: TextButton(
                      key: const Key('route-builder-cancel-generating'),
                      style: TextButton.styleFrom(
                        // The button's own coral is 3.7:1 on this panel.
                        foregroundColor: theme.colorScheme.onSurface,
                        alignment: AlignmentDirectional.centerStart,
                        padding: const EdgeInsets.symmetric(
                            horizontal: AppInsets.gutter),
                      ),
                      onPressed: _cancelGenerating,
                      child: Text(l10n.routeBuilderCancelGenerating),
                    ),
                  ),
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ],
              ),
            ),
          // The next-tap hint, shown until a line is drawn, waits for a
          // notice's answer on a phone on its side, where its two lines at
          // large text are height the notice's offer needs.
          if (_dragIndex != null ||
              !_generating &&
                  !(sideways &&
                      _waypoints.length < 2 &&
                      (_loopNotice?.asks ?? false)))
            _StatusRow(
              distanceM: _distanceM,
              elevationGainM: _elevationGainM,
              routing: _routing,
              saving: _saving,
              waypointCount: _waypoints.length,
              mode: _mode,
              dragIndex: _dragIndex,
              onCancelDrag: () => setState(() => _dragIndex = null),
              onDeleteDragged: _deleteSelectedWaypoint,
            ),
          if (_locateProblem case final problem?)
            Padding(
              key: const Key('route-builder-locate-note'),
              padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(problem.message,
                        style: theme.textTheme.bodyMedium),
                  ),
                  LocateProblemButton(problem: problem, onRetry: _locate),
                ],
              ),
            ),
        ],
      ),
    );
    // Any placed waypoint is unsaved work (Save pops directly after
    // persisting, which bypasses the guard).
    return DiscardGuard(
      isDirty: () => _waypoints.isNotEmpty,
      child: scaffold,
    );
  }
}

/// The place search over the map's top edge, where Explore's search bar sits.
class _PlaceSearchBar extends StatelessWidget {
  const _PlaceSearchBar({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final shape = BorderRadius.circular(AppRadius.pill);
    return Material(
      color: theme.colorScheme.surface,
      elevation: 2,
      borderRadius: shape,
      child: Theme(
        data: theme.copyWith(
          inputDecorationTheme: InputDecorationThemeData(
            border: OutlineInputBorder(borderRadius: shape),
          ),
        ),
        child: AppSearchField(
          controller: controller,
          focusNode: focusNode,
          hint: l10n.routeBuilderSearchHint,
          clearTooltip: l10n.commonClearSearch,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// Available routing profiles surfaced to the user. Maps to
/// [OsrmProfile] for road/trail and bypasses OSRM for straight.
enum RouteBuilderMode { trail, road, straight }

String _modeLabel(AppLocalizations l10n, RouteBuilderMode m) => switch (m) {
      RouteBuilderMode.trail => l10n.routeBuilderModeTrail,
      RouteBuilderMode.road => l10n.routeBuilderModeRoad,
      RouteBuilderMode.straight => l10n.routeBuilderModeStraight,
    };

/// Format the user-visible message for a saveRoute failure. Pure
/// function — extracted so the catch branch in `_save` stays a
/// one-liner and the rate-limit / generic split is unit-testable
/// without driving the full widget tree.
///
/// Behaviour:
///   - PostgrestException with the rate-limit signature (P0001 +
///     migration 20260907_001 message) becomes the localized "wait
///     N minutes" sentence from the ARB catalogue.
///   - LateInitializationError (Supabase SDK's `late client` field
///     read before init) or a StateError carrying the "bootstrap"
///     signature from [ApiClient] surface as the offline-mode
///     message. This catches the case where Supabase init failed
///     silently in `main.dart` and a call slipped past the null-guard
///     on `apiClient` (defence in depth — the primary fix is to
///     leave `api == null` so the user can't reach this path at all).
///   - Anything else falls through to the classified friendly copy;
///     the raw detail (RLS denials, FK violations, network errors)
///     stays in debugPrint only.
String formatSaveRouteError(Object e, [BuildContext? context]) {
  if (e is PostgrestException) {
    final info = parseRateLimitError(code: e.code, message: e.message);
    if (info != null) {
      // Looked up off the English catalogue when the caller has no
      // context (only the unit tests do) rather than re-spelling the
      // sentence here — a hardcoded copy of a translated string is
      // exactly what § 744 removed.
      return rateLimitMessage(
        context != null
            ? AppLocalizations.of(context)
            : lookupAppLocalizations(const Locale('en')),
        info,
      );
    }
  }
  // `LateInitializationError` is not a public type in dart:core — the
  // SDK throws a private subclass of `Error` whose `toString()` begins
  // with the literal `"LateInitializationError:"`. Match on the string
  // signature rather than `is`. Pair with the StateError signature
  // from `ApiClient`'s bootstrap guard so both error sites surface the
  // same friendly copy.
  if ((e is Error && e.toString().startsWith('LateInitializationError')) ||
      (e is StateError &&
          e.message.contains('Supabase.initialize'))) {
    return context != null
        ? AppLocalizations.of(context).routeBuilderServerUnreachable
        : "Can't reach the server. Sign in or check your connection and try again.";
  }
  debugPrint('route builder save failed: $e');
  return context != null
      ? AppLocalizations.of(context)
          .routeBuilderSaveFailed(friendlyError(AppLocalizations.of(context), e))
      : 'Save failed. Please try again.';
}

String _surfaceFor(RouteBuilderMode mode) {
  return switch (mode) {
    RouteBuilderMode.trail => 'trail',
    RouteBuilderMode.road => 'road',
    RouteBuilderMode.straight => 'mixed',
  };
}

/// Sum great-circle distances between consecutive waypoints. Re-uses
/// the haversine helper from `run_stats`.
@visibleForTesting
double straightLineDistance(List<cm.Waypoint> points) {
  if (points.length < 2) return 0;
  var total = 0.0;
  for (var i = 1; i < points.length; i++) {
    total += haversineMetres(
      points[i - 1].lat,
      points[i - 1].lng,
      points[i].lat,
      points[i].lng,
    );
  }
  return total;
}

/// Slice the polyline into [LatLng] runs by overlap span — used to
/// draw the purple over-stroke on retraced sections. Public so the
/// widget test can assert the slicing without mounting the screen.
List<List<LatLng>> overlapLatLngsFor(
  List<cm.Waypoint> polyline,
  List<OverlapSpan> spans,
) {
  if (spans.isEmpty) return const [];
  final out = <List<LatLng>>[];
  for (final span in spans) {
    if (span.startIndex >= polyline.length) continue;
    final end = span.endIndex.clamp(0, polyline.length - 1);
    final slice = <LatLng>[
      for (var i = span.startIndex; i <= end; i++)
        LatLng(polyline[i].lat, polyline[i].lng),
    ];
    if (slice.length >= 2) out.add(slice);
  }
  return out;
}

class _StatusRow extends StatelessWidget {
  final double distanceM;
  final double elevationGainM;
  final bool routing;
  final bool saving;
  final int waypointCount;
  final RouteBuilderMode mode;
  final int? dragIndex;
  final VoidCallback onCancelDrag;
  final VoidCallback onDeleteDragged;

  const _StatusRow({
    required this.distanceM,
    required this.elevationGainM,
    required this.routing,
    required this.saving,
    required this.waypointCount,
    required this.mode,
    required this.dragIndex,
    required this.onCancelDrag,
    required this.onDeleteDragged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    String label;
    if (dragIndex != null) {
      // Pinning the affordance hierarchy: PRIMARY action is move,
      // SECONDARY is delete, TERTIARY is cancel. The label leads with
      // "Tap anywhere" because that's the move gesture; the two
      // icons cover the other two intents.
      label = l10n.routeBuilderTapToMovePoint(dragIndex! + 1);
    } else if (waypointCount == 0) {
      // Surface the current routing mode in the empty hint so flipping
      // Trail / Road / Straight gives immediate visual feedback even
      // before the user places two waypoints (otherwise the mode
      // toggle looks dead until there's a polyline to reshape).
      label = l10n.routeBuilderEmptyHint(_modeLabel(l10n, mode));
    } else if (waypointCount == 1) {
      // One waypoint placed — same rationale: show the mode so the
      // user can compose the toggle + next tap with confidence.
      label = l10n.routeBuilderOnePointHint(_modeLabel(l10n, mode));
    } else {
      final unit = activeDistanceUnit;
      final distance = UnitFormat.distance(distanceM, unit);
      label = elevationGainM > 0
          ? l10n.routeBuilderStatusGain(
              distance,
              UnitFormat.elevation(elevationGainM, unit),
              waypointCount)
          : l10n.routeBuilderStatusNoGain(distance, waypointCount);
    }
    return Container(
      key: const Key('route-builder-status'),
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: theme.textTheme.bodyMedium)),
          if (dragIndex != null) ...[
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 20),
              tooltip: l10n.routeBuilderDeletePoint(dragIndex! + 1),
              color: theme.colorScheme.error,
              onPressed: onDeleteDragged,
              constraints:
                  const BoxConstraints(minWidth: 48, minHeight: 48),
            ),
            IconButton(
              icon: const Icon(Icons.close, size: 18),
              tooltip: l10n.routeBuilderCancelDrag,
              onPressed: onCancelDrag,
              constraints:
                  const BoxConstraints(minWidth: 48, minHeight: 48),
            ),
          ] else if (routing || saving) ...[
            const SizedBox(width: 8),
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
          ] else
            const SizedBox(width: 12),
        ],
      ),
    );
  }
}

/// Bottom-sheet listing every waypoint as a reorderable row — the
/// accessible alternative to the map-only pin gestures. Reordering
/// (explicit drag handle, so TalkBack exposes a semantics action) or
/// deleting a row applies immediately through [onApply]; the sheet
/// keeps its own ordered copy so back-to-back edits don't wait on the
/// parent's OSRM re-route. Each mutation is narrated via [announce]
/// (WCAG 4.1.3 — mirrors the screen's `_announceA11yState` pattern).
class WaypointListSheet extends StatefulWidget {
  const WaypointListSheet({
    super.key,
    required this.waypoints,
    required this.onApply,
    required this.announce,
    this.landed,
  });

  final List<cm.Waypoint> waypoints;

  /// The route's points each time they change, whoever changed them.
  final ValueListenable<List<cm.Waypoint>>? landed;
  final ValueChanged<List<cm.Waypoint>> onApply;
  final ValueChanged<String> announce;

  @override
  State<WaypointListSheet> createState() => _WaypointListSheetState();
}

class _WaypointListSheetState extends State<WaypointListSheet> {
  late final List<cm.Waypoint> _items = List.of(widget.waypoints);
  // Row identity for ReorderableListView keys. Coordinates can't key
  // the rows — a closed loop carries the same lat/lng at both ends.
  int _nextId = 0;
  late final List<int> _ids =
      List.generate(widget.waypoints.length, (_) => _nextId++);

  @override
  void initState() {
    super.initState();
    widget.landed?.addListener(_onLanded);
  }

  @override
  void dispose() {
    widget.landed?.removeListener(_onLanded);
    super.dispose();
  }

  void _onLanded() {
    final pins = widget.landed!.value;
    if (listEquals(pins, _items)) return;
    setState(() {
      _items
        ..clear()
        ..addAll(pins);
      _ids
        ..clear()
        ..addAll([for (final _ in pins) _nextId++]);
    });
  }

  void _onReorder(int oldIndex, int newIndex) {
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex == oldIndex) return;
    setState(() {
      _items.insert(newIndex, _items.removeAt(oldIndex));
      _ids.insert(newIndex, _ids.removeAt(oldIndex));
    });
    widget.onApply(List.of(_items));
    widget.announce(
      AppLocalizations.of(context)
          .routeBuilderPointMovedTo(oldIndex + 1, newIndex + 1),
    );
  }

  void _removeAt(int index) {
    setState(() {
      _items.removeAt(index);
      _ids.removeAt(index);
    });
    widget.onApply(List.of(_items));
    widget.announce(
      AppLocalizations.of(context).routeBuilderPointRemoved(index + 1),
    );
    if (_items.isEmpty) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // The list rows bring their own 16 dp inset, so the sheet adds none
    // beside them; SheetScaffold still lifts the list off the nav bar.
    return SheetScaffold(
      padding: const EdgeInsets.only(bottom: 16),
      title: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Text(l10n.routeBuilderPointList),
      ),
      scrollBody: false,
      body: ReorderableListView.builder(
        shrinkWrap: true,
        buildDefaultDragHandles: false,
        itemCount: _items.length,
        onReorder: _onReorder,
        itemBuilder: (context, i) {
          final w = _items[i];
          final tag = i == 0
              ? l10n.routeBuilderPointStart
              : (i == _items.length - 1 && i > 0
                  ? l10n.routeBuilderPointEnd
                  : null);
          return ListTile(
            key: ValueKey(_ids[i]),
            leading: CircleAvatar(
              radius: 14,
              child: Text('${i + 1}'),
            ),
            title: Text(
              '${w.lat.toStringAsFixed(5)}, ${w.lng.toStringAsFixed(5)}',
              style: theme.textTheme.bodyMedium,
            ),
            subtitle: tag == null ? null : Text(tag),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: l10n.routeBuilderDeletePoint(i + 1),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _removeAt(i),
                ),
                ReorderableDragStartListener(
                  index: i,
                  child: Semantics(
                    excludeSemantics: true,
                    label: l10n.routeBuilderReorderPoint(i + 1),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: Icon(Icons.drag_handle),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Generate-Loop dialog. Owns its own TextEditingController via a
/// proper State object so the controller's lifecycle is bound to
/// the dialog widget tree — `dispose()` runs when the dialog
/// unmounts (after the pop animation completes), which is what
/// Flutter's ChangeNotifier disposal contract expects.
class _GenerateLoopDialog extends StatefulWidget {
  final DistanceUnit unit;

  /// What the runner asked for last on this screen, to start from.
  final _LoopAsk? last;
  const _GenerateLoopDialog({required this.unit, this.last});

  @override
  State<_GenerateLoopDialog> createState() => _GenerateLoopDialogState();
}

class _GenerateLoopDialogState extends State<_GenerateLoopDialog> {
  late final TextEditingController _ctl =
      TextEditingController(text: _openingDistance());
  final TextEditingController _streetCtl = TextEditingController();
  late LoopPreference? _preference = widget.last?.preference;
  late List<String> _allowed = widget.last?.allowedStreets ?? const [];

  double get _unitMetres => widget.unit == DistanceUnit.mi ? 1609.344 : 1000;

  String _openingDistance() {
    final last = widget.last;
    if (last == null) return widget.unit == DistanceUnit.mi ? '3' : '5';
    return (last.metres / _unitMetres)
        .toStringAsFixed(2)
        .replaceFirst(RegExp(r'\.?0+$'), '');
  }

  void _allowStreet() {
    if (refuseTooLong(context, [_streetCtl])) return;
    setState(() => _allowed = addAllowedStreet(_allowed, _streetCtl.text));
    _streetCtl.clear();
  }

  @override
  void dispose() {
    _ctl.dispose();
    _streetCtl.dispose();
    super.dispose();
  }

  void _submit() {
    final v = parseTypedDecimal(_ctl.text);
    if (v == null || v <= 0) {
      Navigator.pop(context);
      return;
    }
    if (refuseTooLong(context, [_streetCtl])) return;
    Navigator.pop(context, (
      metres: v * _unitMetres,
      preference: _preference,
      // A name still in the field was meant too.
      allowedStreets: addAllowedStreet(_allowed, _streetCtl.text),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final label = widget.unit == DistanceUnit.mi ? 'mi' : 'km';
    return AlertDialog(
      title: Text(l10n.routeBuilderGenerateLoop),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            l10n.routeBuilderLoopDialogBody,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          // semantics-children: names a field that shows no label or hint of its own
          Semantics(
            label: l10n.routeBuilderLoopDialogBody,
            child: TextField(
              controller: _ctl,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(suffixText: label),
              onSubmitted: (_) => _submit(),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            l10n.routeBuilderLoopPreferenceLabel,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final option in <LoopPreference?>[
                null,
                ...LoopPreference.values,
              ])
                wrappingChoiceChip(
                  key: ValueKey('loop-preference-${option?.wire ?? 'none'}'),
                  label: switch (option) {
                    null => l10n.routeBuilderLoopPreferenceNone,
                    LoopPreference.quiet => l10n.routeBuilderLoopPreferenceQuiet,
                    LoopPreference.scenic =>
                      l10n.routeBuilderLoopPreferenceScenic,
                    LoopPreference.culDeSac =>
                      l10n.routeBuilderLoopPreferenceCulDeSac,
                    LoopPreference.quietStrict =>
                      l10n.routeBuilderLoopPreferenceQuietStrict,
                  },
                  selected: _preference == option,
                  onSelected: (_) => setState(() => _preference = option),
                ),
            ],
          ),
          if (_preference == LoopPreference.quietStrict) ...[
            const SizedBox(height: 16),
            Text(
              l10n.routeBuilderAllowStreetLabel,
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const SizedBox(height: 4),
            Text(
              l10n.routeBuilderAllowStreetHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            for (final street in _allowed)
              Row(
                children: [
                  Expanded(child: Text(street)),
                  IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: l10n.routeBuilderAllowStreetRemove(street),
                    onPressed: () => setState(() => _allowed = [
                          for (final s in _allowed)
                            if (s != street) s,
                        ]),
                  ),
                ],
              ),
            if (_allowed.length < kMaxAllowedStreets)
              TextField(
                key: const Key('route-builder-allow-street'),
                controller: _streetCtl,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.done,
                buildCounter: charLimitCounter(
                    _streetCtl, kMaxAllowedStreetChars,
                    onlyOver: true),
                decoration: InputDecoration(
                  labelText: l10n.routeBuilderAllowStreetField,
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.add),
                    tooltip: l10n.routeBuilderAllowStreetAdd,
                    onPressed: _allowStreet,
                  ),
                ),
                onEditingComplete: _allowStreet,
              ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.routeBuilderCancel),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(l10n.routeBuilderGenerate),
        ),
      ],
    );
  }
}

class _ModeToggle extends StatelessWidget {
  final RouteBuilderMode mode;
  final ValueChanged<RouteBuilderMode>? onChanged;

  const _ModeToggle({required this.mode, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: theme.dividerColor),
      ),
      // The earlier field report here — "the text wraps to the next line for
      // Road and Straight items" — was the segmented control dividing the map
      // overlay's width three ways. `maxLines: 1` + a fade stopped the wrap
      // and started losing characters instead: Spanish "Sendero" got 36.7 px
      // of the 52.5 it needs at 320 dp / 1.0x. Chips are sized by their own
      // labels, so neither happens. The chips then reflowed onto a second run
      // at 1.3x, which on a floating map overlay is a half-empty pill grown
      // into the Locate FAB. A segmented track scrolls as one block rather
      // than splitting across rows (conventions.md, "Content whose axis is
      // its information may scroll itself"); the unbounded width lays the
      // chips out as one run.
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ChoiceChipRow<RouteBuilderMode>(
          options: [
            ChoiceChipOption(
              value: RouteBuilderMode.trail,
              label: l10n.routeBuilderModeTrail,
              icon: Icons.terrain,
            ),
            ChoiceChipOption(
              value: RouteBuilderMode.road,
              label: l10n.routeBuilderModeRoad,
              icon: Icons.directions_car_outlined,
            ),
            ChoiceChipOption(
              value: RouteBuilderMode.straight,
              label: l10n.routeBuilderModeStraight,
              icon: Icons.straighten,
            ),
          ],
          selected: mode,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

typedef _LoopChoice = ({
  double metres,
  LoopPreference? preference,
  List<String> allowedStreets,
});

typedef _LoopAsk = ({
  LatLng centre,
  double metres,
  LoopPreference? preference,
  List<String> allowedStreets,
});

/// A loop the phone routed itself.
typedef _DeviceLoop = ({
  List<cm.Waypoint> pins,
  List<cm.Waypoint> line,
  double distanceM,
  int failedSegments,
});

/// One loop being generated, and what the page said about the route it is to
/// replace.
class _LoopRun {
  _LoopRun({required this.notice, required this.framing});

  final _LoopNotice? notice;
  final bool framing;

  /// The runner has moved the map since, so the loop lands without taking the
  /// camera.
  bool cameraMoved = false;

  final Completer<void> _ended = Completer<void>();

  Future<void> get ended => _ended.future;
  bool get isOver => _ended.isCompleted;

  void end() {
    if (!isOver) _ended.complete();
  }
}

class _LoopNotice {
  const _LoopNotice({
    this.servedStrict,
    this.preferenceMissed = false,
    this.reason,
    this.shorterLoop,
    this.missedLength,
    this.longerLoop,
    this.quietReachM,
    this.quietReachCapped = false,
    this.allowedUsed = const [],
    this.allowedNotFound = const [],
    this.allowedUnreported = false,
    this.allowedNotNeeded = false,
    this.offersOtherStart = false,
    this.movingStart = false,
    this.proUpsell = false,
    this.preferenceUnused = false,
    this.failed,
    this.earlier,
  });

  /// What to say about [reply], with a loop of [drawnM] on the map.
  factory _LoopNotice.ofReply(
    _LoopAsk ask,
    RouteGenerateReply reply, {
    required double drawnM,
  }) {
    final strictAsked = ask.preference == LoopPreference.quietStrict;
    final strictServed = strictAsked && reply.preferenceApplied;
    final reason = reply.strictFallbackReason;
    final missed = !isWithinAcceptBand(
      targetDistanceMetres: ask.metres,
      actualDistanceMetres: drawnM,
    );
    final used = reply.allowedStreetsUsed;
    final notFound = reply.allowedStreetsNotFound;
    final named = strictAsked ? ask.allowedStreets.length : 0;
    return _LoopNotice(
      servedStrict: strictServed ? reply.loop : null,
      preferenceMissed:
          ask.preference != null && !strictAsked && !reply.preferenceApplied,
      reason: reason,
      shorterLoop: reply.shorterQuietLoop,
      // A strict ask that was not served already says why, in one sentence.
      missedLength: missed && reason == null
          ? (target: ask.metres, drawn: drawnM)
          : null,
      // One other length on offer at a time, and the quiet one was asked for.
      longerLoop: switch (reply.largestLoopM) {
        final metres? when missed && reply.shorterQuietLoop == null => (
            centre: ask.centre,
            metres: metres,
            preference: ask.preference,
            allowedStreets: ask.allowedStreets,
          ),
        _ => null,
      },
      // The shorter loop on offer says what this start can do better.
      quietReachM: reason == StrictFallbackReason.startNotQuiet ||
              reply.shorterQuietLoop != null
          ? null
          : reply.quietNetworkM,
      quietReachCapped: reply.quietNetworkCapped,
      allowedUsed: used ?? const [],
      allowedNotFound: notFound ?? const [],
      // A server that reads the list always answers with both.
      allowedUnreported:
          strictServed && named > 0 && used == null && notFound == null,
      allowedNotNeeded: strictServed &&
          used != null &&
          used.isEmpty &&
          named > (notFound?.length ?? 0),
      offersOtherStart: missed ||
          reply.shorterQuietLoop != null ||
          switch (reason) {
            StrictFallbackReason.startNotQuiet ||
            StrictFallbackReason.crossingCap ||
            StrictFallbackReason.distance =>
              true,
            StrictFallbackReason.undetermined ||
            StrictFallbackReason.unavailable ||
            null =>
              false,
          },
    );
  }

  /// The loop on the map when it keeps the quiet-streets rules.
  final ServedLoop? servedStrict;
  final bool preferenceMissed;
  final StrictFallbackReason? reason;
  final ServedLoop? shorterLoop;

  /// Set when the loop on the map is not close to the length asked for.
  final ({double target, double drawn})? missedLength;

  /// The ask for the longest clean loop the server found.
  final _LoopAsk? longerLoop;
  final double? quietReachM;
  final bool quietReachCapped;
  final List<String> allowedUsed;
  final List<String> allowedNotFound;
  final bool allowedUnreported;
  final bool allowedNotNeeded;

  /// The runner has a choice to make about this loop: keep it, or start
  /// somewhere else.
  final bool offersOtherStart;

  /// The runner chose another start and has yet to generate from it.
  final bool movingStart;

  /// The notice waits for the runner's answer.
  bool get asks => offersOtherStart || movingStart;

  /// The server refused because the runner is not Pro, and the loop on the
  /// map is the phone's own.
  final bool proUpsell;

  /// A street preference was chosen and the phone's own loop ignores it.
  final bool preferenceUnused;

  /// No loop was drawn, in the runner's words, with a [shorterLoop] on offer.
  final String? failed;

  /// What was said about the route still on the map, back once a [failed] or
  /// [movingStart] notice is put away.
  final _LoopNotice? earlier;

  /// What is said about the route on the map: this, or the [earlier] notice
  /// where this one is about a loop that is not there.
  _LoopNotice? get ofRoute => failed != null || movingStart ? earlier : this;

  /// The runner keeps this loop: the choices go, and what is true of the loop
  /// (its crossings, that it may run along a busy road) stays.
  _LoopNotice? kept() => failed != null || movingStart
      ? earlier
      : _LoopNotice(
          servedStrict: servedStrict,
          preferenceMissed: preferenceMissed,
          reason: reason,
          allowedUsed: allowedUsed,
          allowedNotFound: allowedNotFound,
          allowedUnreported: allowedUnreported,
          allowedNotNeeded: allowedNotNeeded,
        );

  bool get hasContent =>
      servedStrict != null ||
      preferenceMissed ||
      reason != null ||
      missedLength != null ||
      movingStart ||
      proUpsell ||
      failed != null;
}

/// "High Street: traffic signal", as the card and the map marker both say it.
String _crossingLine(AppLocalizations l10n, LoopCrossing c) =>
    l10n.routeBuilderLoopCrossingLine(
      c.roadName ?? l10n.routeBuilderLoopCrossingUnnamedRoad,
      switch (c.control) {
        CrossingControl.signal => l10n.routeBuilderLoopCrossingSignal,
        CrossingControl.stop => l10n.routeBuilderLoopCrossingStop,
        CrossingControl.marked => l10n.routeBuilderLoopCrossingMarked,
        CrossingControl.noneMapped => l10n.routeBuilderLoopCrossingNoneMapped,
      },
    );

/// The square badge of one busy-road crossing, the same on the map and beside
/// its line in the card. Square, so it never reads as a waypoint pin.
class _CrossingBadge extends StatelessWidget {
  const _CrossingBadge({required this.control});

  final CrossingControl control;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.ofTheme(theme);
    return Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        color: semantic.warning,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: theme.colorScheme.surface, width: 2),
      ),
      child: Icon(
        switch (control) {
          CrossingControl.signal => Icons.traffic,
          CrossingControl.stop => Icons.pan_tool,
          CrossingControl.marked => Icons.directions_walk,
          CrossingControl.noneMapped => Icons.question_mark,
        },
        size: 16,
        color: semantic.onWarning,
      ),
    );
  }
}

class _CrossingMarker extends StatelessWidget {
  const _CrossingMarker({required this.crossing});

  final LoopCrossing crossing;

  @override
  Widget build(BuildContext context) {
    final line = _crossingLine(AppLocalizations.of(context), crossing);
    return Tooltip(
      message: line,
      triggerMode: TooltipTriggerMode.tap,
      excludeFromSemantics: true,
      child: Semantics(
        label: line,
        excludeSemantics: true,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [_CrossingBadge(control: crossing.control)],
        ),
      ),
    );
  }
}

/// What the server said about the loop on the map: a quiet-streets loop's
/// busy-road crossings, or why the ask was not met and what the runner can do
/// about it. Text wraps rather than truncates.
class _LoopNoticeCard extends StatelessWidget {
  const _LoopNoticeCard({
    required this.notice,
    required this.short,
    required this.closes,
    required this.onUseShorterLoop,
    required this.onTryLonger,
    required this.onKeep,
    required this.onTryOtherStart,
    required this.onGenerate,
    required this.onShowCrossing,
  });

  final _LoopNotice notice;

  /// Too low for the words over the choices: the first choice then stands
  /// whole beside the words, or above them where the card is too narrow, and
  /// the rest scrolls.
  final bool short;

  /// Whether the card carries its own close button.
  final bool closes;

  final VoidCallback onUseShorterLoop;
  final VoidCallback onTryLonger;
  final VoidCallback onKeep;
  final VoidCallback onTryOtherStart;
  final VoidCallback? onGenerate;
  final ValueChanged<LoopCrossing> onShowCrossing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final strict = notice.servedStrict;
    final crossings = strict?.crossings;
    final shorter = notice.shorterLoop;
    final longer = notice.longerLoop;
    final deadEnds = strict?.deadEnds ?? 0;
    final runTwiceM = strict?.runTwiceM ?? 0;
    Widget line(String text) => Text(text, style: theme.textTheme.bodyMedium);
    final before = <String>[
      ?notice.failed,
      if (notice.movingStart) l10n.routeBuilderLoopMoveMap,
      if (notice.preferenceUnused) l10n.routeBuilderLoopPreferenceNotApplied,
      if (notice.preferenceMissed) l10n.routeBuilderLoopPreferenceNotFollowed,
      if (notice.reason case final reason?)
        switch (reason) {
          StrictFallbackReason.startNotQuiet =>
            l10n.routeBuilderLoopStrictStartNotQuiet,
          StrictFallbackReason.crossingCap =>
            l10n.routeBuilderLoopStrictCrossingCap,
          StrictFallbackReason.distance => l10n.routeBuilderLoopStrictDistance,
          StrictFallbackReason.undetermined ||
          StrictFallbackReason.unavailable =>
            l10n.routeBuilderLoopStrictUnavailable,
        },
      if (notice.missedLength case final missed?)
        l10n.routeBuilderLoopLengthMissed(
          formatDistanceForPref(missed.target),
          formatDistanceForPref(missed.drawn),
        ),
      if (strict != null)
        crossings == null
            ? l10n.routeBuilderLoopCrossingsUnknown
            : l10n.routeBuilderLoopCrossings(crossings.length),
    ];
    final after = <String>[
      if (deadEnds > 0)
        l10n.routeBuilderLoopDeadEnds(deadEnds)
      else if (strict != null && strict.padded)
        l10n.routeBuilderLoopPadded,
      // Under this it is the odd corner, not something a runner would notice.
      if (runTwiceM >= 100)
        l10n.routeBuilderLoopRunTwice(formatDistanceForPref(runTwiceM)),
      if (notice.allowedUsed.isNotEmpty)
        l10n.routeBuilderLoopAllowedUsed(formatList(l10n, notice.allowedUsed)),
      if (notice.allowedNotFound.isNotEmpty)
        l10n.routeBuilderLoopAllowedNotFound(
            formatList(l10n, notice.allowedNotFound)),
      if (notice.allowedNotNeeded) l10n.routeBuilderLoopAllowedNotNeeded,
      if (notice.allowedUnreported) l10n.routeBuilderLoopAllowedUnreported,
      if (notice.quietReachM case final reach?)
        notice.quietReachCapped
            ? l10n.routeBuilderLoopQuietReachAtLeast(
                formatDistanceForPref(reach))
            : l10n.routeBuilderLoopQuietReach(formatDistanceForPref(reach)),
      if (shorter != null && shorter.padded)
        l10n.routeBuilderLoopShorterPadded,
    ];
    // Lined up under the sentence, with the width left to the words.
    final choiceStyle = TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.sm));
    final choices = <({Key key, String label, VoidCallback? onPressed})>[
      if (shorter != null)
        (
          key: const Key('route-builder-use-shorter-loop'),
          label: l10n.routeBuilderLoopUseShorter(
              formatDistanceForPref(shorter.distanceM)),
          onPressed: onUseShorterLoop,
        ),
      if (longer != null)
        (
          key: const Key('route-builder-try-longer-loop'),
          label: l10n
              .routeBuilderLoopTryLonger(formatDistanceForPref(longer.metres)),
          onPressed: onTryLonger,
        ),
      if (notice.offersOtherStart)
        (
          key: const Key('route-builder-try-other-start'),
          label: l10n.routeBuilderLoopTryOtherStart,
          onPressed: onTryOtherStart,
        ),
      if (notice.movingStart)
        (
          key: const Key('route-builder-generate-here'),
          label: l10n.routeBuilderGenerateLoop,
          onPressed: onGenerate,
        ),
    ];
    final buttons = <Widget>[
      for (final c in choices)
        TextButton(
          key: c.key,
          style: choiceStyle,
          onPressed: c.onPressed,
          child: Text(c.label),
        ),
    ];
    final words = <Widget>[
      for (final text in before) line(text),
      if (crossings != null)
        for (final c in crossings)
          _CrossingRow(
            crossing: c,
            onTap: () => onShowCrossing(c),
          ),
      for (final text in after) line(text),
      if (notice.proUpsell)
        ProUpsellLink(
          message: l10n.routeBuilderLoopProUpsell,
          style: theme.textTheme.bodyMedium,
        ),
    ];
    Widget scroll(List<Widget> children) => _NoticeScroll(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        );
    Widget wrap(Iterable<Widget> some) =>
        Wrap(spacing: AppSpace.lg, children: [...some]);
    Widget head(Widget body) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: body),
            if (closes)
              IconButton(
                key: const Key('route-builder-keep-loop'),
                icon: const Icon(Icons.close),
                tooltip: notice.failed != null || notice.movingStart
                    ? l10n.commonDismiss
                    : l10n.routeBuilderLoopKeep,
                onPressed: onKeep,
              ),
          ],
        );
    const key = Key('route-builder-loop-notice');
    if (short) {
      return ListCard.flush(
        key: key,
        margin: EdgeInsets.zero,
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(AppSpace.smPlus, AppSpace.xs,
              closes ? 0 : AppSpace.smPlus, AppSpace.xs),
          child: head(
            buttons.isEmpty
                ? scroll(words)
                : LayoutBuilder(builder: (context, room) {
                    final offer = _textButtonWidth(context, choices.first.label);
                    final beside = room.maxWidth - offer - AppSpace.md >=
                        MediaQuery.textScalerOf(context).scale(100);
                    if (!beside) {
                      return scroll([
                        // One whole line, a little smaller where a long
                        // language needs it: a second would not fit the card.
                        FittedBox(
                            fit: BoxFit.scaleDown, child: buttons.first),
                        ...words,
                        wrap(buttons.skip(1)),
                      ]);
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: AppSpace.md,
                      children: [
                        Expanded(
                            child: scroll([...words, wrap(buttons.skip(1))])),
                        buttons.first,
                      ],
                    );
                  }),
          ),
        ),
      );
    }
    return ListCard(
      key: key,
      margin: EdgeInsets.zero,
      dense: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(child: head(scroll(words))),
          // Its own half, so the choices show without scrolling past the text
          // and neither can overflow the card on a short map.
          if (buttons.isNotEmpty)
            Flexible(child: _NoticeScroll(child: wrap(buttons))),
        ],
      ),
    );
  }
}

/// How wide [label] is on one line of a text button at the reader's text size.
double _textButtonWidth(BuildContext context, String label) {
  final theme = Theme.of(context);
  final text = TextPainter(
    text: TextSpan(
      text: label,
      style: theme.textButtonTheme.style?.textStyle?.resolve(const {}) ??
          theme.textTheme.labelLarge,
    ),
    maxLines: 1,
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = text.width.ceilToDouble();
  text.dispose();
  return width;
}

/// Scrolls with its bar always showing, so a line or a button past the edge
/// at a large text size is never missed.
class _NoticeScroll extends StatefulWidget {
  const _NoticeScroll({required this.child});

  final Widget child;

  @override
  State<_NoticeScroll> createState() => _NoticeScrollState();
}

class _NoticeScrollState extends State<_NoticeScroll> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scrollbar(
        controller: _controller,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _controller,
          // Room for the bar beside the words.
          padding: const EdgeInsetsDirectional.only(end: AppSpace.sm),
          child: widget.child,
        ),
      );
}

/// One crossing in the card: a tap shows it on the map.
class _CrossingRow extends StatelessWidget {
  const _CrossingRow({required this.crossing, required this.onTap});

  final LoopCrossing crossing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints:
              const BoxConstraints(minHeight: kMinInteractiveDimension),
          child: Row(
            children: [
              _CrossingBadge(control: crossing.control),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  _crossingLine(AppLocalizations.of(context), crossing),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What Draw mode is doing: the hint while drawing, then the last
/// drawing's score and verdict. Text wraps rather than truncates, so it
/// stays whole at large OS text scales.
class _DrawStatusCard extends StatelessWidget {
  const _DrawStatusCard({required this.drawing, required this.fidelity});

  final bool drawing;
  final ArtFidelity? fidelity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final f = fidelity;
    final verdict = f == null
        ? null
        : switch (f.verdict) {
            FidelityVerdict.close => l10n.routeBuilderDrawMatchClose,
            FidelityVerdict.rough => l10n.routeBuilderDrawMatchRough,
            FidelityVerdict.poor => l10n.routeBuilderDrawMatchPoor,
          };
    return ListCard(
      key: const Key('route-builder-draw-status'),
      margin: EdgeInsets.zero,
      dense: true,
      child: Row(
          children: [
            Icon(
              f == null ? Icons.gesture : Icons.auto_awesome,
              size: 20,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: f == null
                  ? Text(l10n.routeBuilderDrawHint,
                      style: theme.textTheme.bodyMedium)
                  : Text(
                      '${l10n.routeBuilderDrawMatch(f.score)} · $verdict',
                      style: theme.textTheme.bodyMedium,
                    ),
            ),
          ],
        ),
    );
  }
}

/// Waypoint pin. Renders a small numbered circle (green start, red
/// end, blue intermediate). The start pin shows a pulsing halo when
/// the route is long enough to close as a loop — visual cue for
/// snap-to-start. While the user is dragging this waypoint, the pin
/// switches to an amber outline.
/// The fill and the glyph colour of a route-builder waypoint pin, from the
/// AA-tuned semantic pairs, so the index or glyph reads on every pin (#1374
/// A11Y-7). Material's green / red / amber / blueGrey under white measured
/// 2.78 / 3.68 / 1.63 / 4.37:1. Start and end also differ by glyph, not by
/// colour alone.
@visibleForTesting
({Color fill, Color on}) waypointPinColors(
  ThemeData theme, {
  required bool isStart,
  required bool isEnd,
  required bool isDragging,
}) {
  final semantic = AppSemanticColors.ofTheme(theme);
  if (isDragging) return (fill: semantic.warning, on: semantic.onWarning);
  if (isStart) return (fill: semantic.success, on: semantic.onSuccess);
  if (isEnd) return (fill: semantic.danger, on: semantic.onDanger);
  return (
    fill: theme.colorScheme.inverseSurface,
    on: theme.colorScheme.onInverseSurface,
  );
}

class _WaypointPin extends StatefulWidget {
  final int index;
  final int total;
  final bool isStart;
  final bool isEnd;
  final bool isDragging;
  final bool pulseStart;

  const _WaypointPin({
    required this.index,
    required this.total,
    required this.isStart,
    required this.isEnd,
    required this.isDragging,
    required this.pulseStart,
  });

  @override
  State<_WaypointPin> createState() => _WaypointPinState();
}

class _WaypointPinState extends State<_WaypointPin>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(duration: AppMotion.pulse, vsync: this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    syncMotionLoop(context, _pulse);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final colors = waypointPinColors(
      Theme.of(context),
      isStart: widget.isStart,
      isEnd: widget.isEnd,
      isDragging: widget.isDragging,
    );
    final color = colors.fill;
    // Drag mode bumps the pin from 22→32 dp + adds a coloured
    // shadow so it visibly "lifts" off the map. Without this the
    // only sign you'd entered drag mode was a colour shift the
    // user might not notice.
    final size = widget.isDragging ? 32.0 : 22.0;
    final pin = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2),
        boxShadow: widget.isDragging
            ? [
                BoxShadow(
                  color: color,
                  blurRadius: 12,
                  spreadRadius: 2,
                ),
              ]
            : null,
      ),
      alignment: Alignment.center,
      // Start and end carry a glyph, so they differ by shape as well as
      // colour; the pins between carry their number.
      child: widget.isStart || widget.isEnd
          ? Icon(
              widget.isStart ? Icons.play_arrow : Icons.sports_score,
              size: widget.isDragging ? 18 : 14,
              color: colors.on,
            )
          : Text(
              '${widget.index + 1}',
              style: TextStyle(
                color: colors.on,
                fontWeight: FontWeight.bold,
                fontSize: widget.isDragging ? 14 : 11,
              ),
            ),
    );
    final n = widget.index + 1;
    final pinLabel = widget.isStart
        ? l10n.routeBuilderWaypointStart(n, widget.total)
        : widget.isEnd
            ? l10n.routeBuilderWaypointEnd(n, widget.total)
            : l10n.routeBuilderWaypoint(n, widget.total);
    // Two pulsing-halo paths: the start-pin "snap to close loop"
    // affordance (existing) and the new "drag in progress" affordance.
    // Either reuses the same `_pulse` controller so the animation
    // stays coordinated when both ever overlap (shouldn't, because
    // pulseStart gates on `_dragIndex == null`).
    final shouldPulse = widget.pulseStart || widget.isDragging;
    if (!shouldPulse) {
      return Semantics(label: pinLabel, excludeSemantics: true, child: pin);
    }
    final ringColor = color;
    final pulsing = AnimatedBuilder(
      animation: _pulse,
      builder: (_, child) {
        final t = _pulse.value;
        final ringScale = 1 + 0.7 * t;
        final ringOpacity = (1 - t).clamp(0.0, 1.0);
        return SizedBox(
          width: widget.isDragging ? 56 : 36,
          height: widget.isDragging ? 56 : 36,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Transform.scale(
                scale: ringScale,
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: ringColor.withValues(alpha: 0.30 * ringOpacity),
                  ),
                ),
              ),
              child!,
            ],
          ),
        );
      },
      child: pin,
    );
    return Semantics(label: pinLabel, excludeSemantics: true, child: pulsing);
  }
}

/// One option in the SaveRouteDialog's "Save to" picker. Kept tiny
/// and screen-local so the dialog doesn't take a dependency on
/// `SocialService` / `ClubView` — the caller does the membership
/// lookup and hands in a flat list.
@visibleForTesting
class RouteClubChoice {
  final String id;
  final String name;
  const RouteClubChoice({required this.id, required this.name});
}

/// Result popped by [SaveRouteDialog]. Promoted alongside the dialog so
/// widget tests can pattern-match on the returned shape.
@visibleForTesting
class SaveDialogResult {
  final String name;
  final bool isPublic;
  final String? description;

  /// The club this route is being saved to, or null for "Personal".
  /// Mirrors web's `?club=<id>` URL parameter on `/routes/new`.
  final String? clubId;

  const SaveDialogResult({
    required this.name,
    required this.isPublic,
    this.description,
    this.clubId,
  });
}

/// Save-route modal. Promoted from file-private so the widget test
/// can pump it in isolation rather than mounting the whole builder
/// (which would need a working MapLibre/OSRM/elevation stack).
///
/// When the caller passes a non-empty [clubChoices], the dialog
/// renders a "Save to" dropdown that lets the user choose between
/// Personal (the default) and any club they're a member of. The
/// picker is hidden entirely when the list is empty so users who
/// aren't in any clubs see the same lean dialog as before.
@visibleForTesting
class SaveRouteDialog extends StatefulWidget {
  final List<RouteClubChoice> clubChoices;

  /// Reads the clubs when the caller has no answer yet. A failure is said
  /// in the picker's place with Retry: hidden, it would save a route meant
  /// for a club as a personal one (decisions § 3452).
  final Future<List<RouteClubChoice>> Function()? loadClubs;

  /// Pre-selected club id. Defaults to null (Personal). When the
  /// caller (e.g. the club-detail "Build route" CTA) wants the
  /// picker to open already pointing at a specific club, it passes
  /// that club's id here. The user can still change it.
  final String? initialClubId;

  const SaveRouteDialog({
    super.key,
    this.clubChoices = const [],
    this.loadClubs,
    this.initialClubId,
  });
  @override
  State<SaveRouteDialog> createState() => _SaveRouteDialogState();
}

class _SaveRouteDialogState extends State<SaveRouteDialog> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  bool _isPublic = false;
  String? _clubId;
  late List<RouteClubChoice> _clubs = widget.clubChoices;
  bool _clubsFailed = false;
  late bool _clubsLoading = widget.loadClubs != null;

  @override
  void initState() {
    super.initState();
    _seedClub();
    if (widget.loadClubs != null) _loadClubs();
  }

  Future<void> _loadClubs() async {
    if (_clubsFailed) {
      setState(() {
        _clubsFailed = false;
        _clubsLoading = true;
      });
    }
    try {
      final clubs = await widget.loadClubs!();
      if (!mounted) return;
      setState(() {
        _clubs = clubs;
        _clubsLoading = false;
        _seedClub();
      });
    } catch (e) {
      debugPrint('SaveRouteDialog: club read failed: $e');
      if (mounted) {
        setState(() {
          _clubsLoading = false;
          _clubsFailed = true;
        });
      }
    }
  }

  void _seedClub() {
    // Seed the picker default from the caller's `initialClubId`, but
    // only if it matches one of the available choices — otherwise
    // fall back to Personal so a stale / wrong id can't put the
    // picker into a non-selectable state.
    final candidate = widget.initialClubId;
    final valid = candidate != null &&
        _clubs.any((c) => c.id == candidate);
    _clubId = valid ? candidate : null;
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final hasClubs = _clubs.isNotEmpty;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.routeBuilderSaveDialogTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FieldColumn(children: [
            TextField(
              controller: _name,
              autofocus: true,
              buildCounter: charLimitCounter(
                  _name, columnLength('routes.name'),
                  onlyOver: true),
              decoration: InputDecoration(
                labelText: l10n.routeBuilderNameLabel,
                hintText: l10n.routeBuilderNameHint,
              ),
            ),
            TextField(
              controller: _description,
              buildCounter: charLimitCounter(
                  _description, columnLength('routes.description'),
                  onlyOver: true),
              decoration: InputDecoration(
                labelText: l10n.routeBuilderDescriptionLabel,
                hintText: l10n.routeBuilderDescriptionHint,
              ),
              maxLines: 3,
            ),
            if (hasClubs) ...[
              DropdownButtonFormField<String?>(
                key: const Key('save-route-dialog-club-picker'),
                initialValue: _clubId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: l10n.routeBuilderSaveToLabel,
                ),
                items: <DropdownMenuItem<String?>>[
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text(l10n.routeBuilderSaveToPersonal),
                  ),
                  for (final c in _clubs)
                    DropdownMenuItem<String?>(
                      value: c.id,
                      child: Text(c.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => setState(() => _clubId = v),
              ),
            ] else if (_clubsLoading)
              InputDecorator(
                key: const Key('save-route-dialog-clubs-loading'),
                decoration: InputDecoration(
                  labelText: l10n.routeBuilderSaveToLabel,
                ),
                child: Text(l10n.commonLoading),
              )
            else if (_clubsFailed)
              AppErrorState.inline(
                key: const Key('save-route-dialog-clubs-error'),
                message: l10n.routeDetailClubsLoadFailed,
                onRetry: _loadClubs,
              ),
          ]),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.routeBuilderMakePublic),
            subtitle: Text(l10n.routeBuilderMakePublicSubtitle),
            value: _isPublic,
            onChanged: (v) => setState(() => _isPublic = v),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.routeBuilderCancel),
        ),
        FilledButton(
          // A route meant for a club would be saved as a personal one.
          onPressed: _clubsLoading && widget.initialClubId != null
              ? null
              : () {
                  final trimmed = _name.text.trim();
                  if (trimmed.isEmpty) return;
                  if (refuseTooLong(context, [_name, _description])) return;
                  final desc = _description.text.trim();
                  Navigator.of(context).pop(SaveDialogResult(
                    name: trimmed,
                    isPublic: _isPublic,
                    description: desc.isEmpty ? null : desc,
                    clubId: _clubId,
                  ));
                },
          child: Text(l10n.routeBuilderSave),
        ),
      ],
    );
  }
}
