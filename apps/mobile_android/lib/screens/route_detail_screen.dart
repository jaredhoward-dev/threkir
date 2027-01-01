import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:core_models/core_models.dart' show DistanceUnit;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppMenuButton, AppSemanticColors,
        AppSpace,
        DetailHero,
        DetailPage,
        KeepAliveChild,
        ListCard,
        SectionHeader,
        SheetScaffold,
        StatGrid,
        StatTile,
        StatusPill,
        motionScrollTo,
        wrappingChip;

import '../ai_disclosure.dart';
import '../apple_watch_route_bridge.dart';
import '../audience_level.dart';
import '../auth_error.dart';
import '../backend_timeout.dart';
import '../course_drive.dart' show DriveMarkerInput, DrivePoint;
import '../course_drive_flag.dart';
import '../detail_map_height.dart';
import '../dev_auto_login.dart' show isLocalSupabaseUrl;
import '../file_name.dart' show safeFileStem;
import '../foreign_row_cleanup.dart' show confirmHeldByNamedOwner;
import '../imported_run_id.dart' show ImportAccountChanged;
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../l10n/number_format.dart';
import '../local_route_store.dart';
import '../main.dart' show pendingStartRunWithRoute;
import '../offline_tile_pack.dart';
import '../preferences.dart';
import '../pro_sellable.dart' show fetchCoachAvailable;
import '../reactive_ble_watch_transport.dart';
import '../route_describe_client.dart';
import '../route_description.dart';
import '../route_geometry.dart' show interpolateAlongRoute;
import '../park_courses.dart';
import '../route_gpx.dart';
import '../route_reverse.dart';
import '../official_distance.dart';
import '../share_sheet.dart';
import '../web_base_url.dart';
import '../widgets/audience_sheet.dart';
import '../roadbook.dart'
    show RoadbookMarker, RoadbookWaypoint, buildRoadbook;
import '../sim_watch_link.dart' show maybeDevBackendUrl;
import '../sim_watch_sync.dart'
    show WatchBleTransport, WatchPushRejected, WatchSyncClient;
import '../social_service.dart' show ClubView, SocialService;
import '../undo_queue.dart';
import '../watch_course.dart';
import '../watch_roadbook.dart';
import 'course_drive_screen.dart';
import 'message_thread_screen.dart';
import 'help_screen.dart' show openGuide;
import 'roadbook_screen.dart';
import '../widgets/ai_disclosure_notice.dart';
import '../widgets/app_bar_actions.dart';
import '../widgets/char_limit_counter.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/live_run_map.dart';
import '../widgets/missing_map_tiles_hint.dart';
import '../widgets/offline_pack_status.dart';
import '../park_course_routes.dart';
import '../widgets/report_sheet.dart';
import '../course_gates.dart' show GatePoint, startFinishShareSpot;
import '../widgets/route_markers_panel.dart';
import '../widgets/route_review_dialog.dart';
import '../race_service.dart';
import '../widgets/course_alerts_section.dart';
import '../widgets/route_conditions.dart';
import '../widgets/route_photos.dart';
import '../widgets/section_scroll_view.dart';
import '../widgets/route_share_card.dart';
import '../widgets/segments_panel.dart';
import '../widgets/send_route_sheet.dart';
import '../widgets/pinned_action_bar.dart';
import '../widgets/pro_upsell_link.dart';
import '../widgets/sign_in_required_state.dart';
import '../widgets/top_banner.dart';
import '../widgets/undo_bar.dart';
import '../xml_text.dart';
import '../screen_names.dart';
import '../widgets/visibility_icon.dart';

/// Pure helper — filter the viewer's club memberships down to clubs
/// they can transfer a route into (owner or admin). Mirrors the
/// equivalent helper for plan templates (see `plan_detail_screen.dart`
/// `adminClubsForPublish`); kept distinct so a future change of policy
/// (e.g. event organisers gain transfer rights) doesn't accidentally
/// loosen the publish path too.
@visibleForTesting
List<ClubView> adminClubsForRouteTransfer(Iterable<ClubView> clubs) {
  return clubs.where((c) => c.isAdmin).toList();
}

/// Public share URL for a route — the `/share/route/{id}` page anyone with
/// the link can open (and that deep-links back into the app). Host comes
/// from `WEB_BASE_URL`, falling back to the prod site; trailing slashes are
/// trimmed. Mirrors web's `${origin}/share/route/${id}` in
/// `routes/[id]/+page.svelte`.
String routeShareUrl(String routeId, {String? webBase}) {
  return '${resolveWebBaseUrl(override: webBase)}/share/route/$routeId';
}

class RouteDetailScreen extends StatefulWidget {
  final cm.Route route;
  final LocalRouteStore routeStore;
  final Preferences preferences;
  final ApiClient? apiClient;
  /// Whether the current user owns this route. Callers opening from
  /// their own library pass `true`; the Explore tab opens read-only.
  final bool isOwner;

  /// Optional SocialService injection for the transfer-to-club sheet.
  /// When `null`, the screen constructs its own against the global
  /// Supabase client. Tests pass a fake.
  final SocialService? social;

  /// Serves the course alerts on a club route; tests pass a fake.
  final RaceService? raceService;

  /// Injectable AI-enhancement call for the "Describe this route"
  /// affordance. Defaults to the real Pro-gated endpoint; tests pass a
  /// stub to exercise the enhance / upgrade / failure paths without a
  /// network or a Supabase session.
  final Future<AiDescriptionResult> Function(RouteDescriptionInput,
      DistanceUnit, String locale, String routeId)? describeAi;

  /// Injectable Pro check. Defaults to `apiClient.isPro()`; tests pass a
  /// fixed value to drive the Pro vs free branch deterministically.
  final Future<bool> Function()? checkPro;

  /// Whether this deploy has the Coach, which writes the AI description.
  /// Defaults to [fetchCoachAvailable]; tests pass a fixed value.
  final Future<bool> Function()? coachAvailableFn;

  /// Backend URL the custom-watch course push is gated on. The watch is
  /// research-tier with no hardware in anyone's hands ([decisions.md § 71]),
  /// so the affordance shows only against a loopback backend — the same rail
  /// the Sim Watch link uses (§ 209). Production reads dotenv; tests pass a
  /// URL to drive either side of the gate.
  final String? devBackendUrl;

  /// Injectable BLE transport for the course push. Defaults to the production
  /// `flutter_reactive_ble` client; tests pass a fake so the push is exercised
  /// with no radio attached.
  final WatchBleTransport Function()? watchTransportFactory;

  /// Offline map packs. The app's shared store unless a test hands one in.
  final OfflineTilePackStore? tilePacks;

  const RouteDetailScreen({
    super.key,
    required this.route,
    required this.routeStore,
    required this.preferences,
    this.apiClient,
    this.isOwner = false,
    this.social,
    this.raceService,
    this.describeAi,
    this.checkPro,
    this.coachAvailableFn,
    this.devBackendUrl,
    this.watchTransportFactory,
    this.tilePacks,
  });

  @override
  State<RouteDetailScreen> createState() => _RouteDetailScreenState();
}

class _RouteDetailScreenState extends State<RouteDetailScreen> {
  /// The page's content inset: every section below the map starts and ends
  /// here, so their headings and actions share two edges (issue #1644).
  static const double _sectionInset = 24;

  late final RaceService _raceService = widget.raceService ?? RaceService();
  late final ParkCourseRouteLookup _parkCourses = ParkCourseRouteLookup((
    ids,
  ) async {
    final api = widget.apiClient;
    if (api == null) return <String>{};
    return api.fetchParkCourseRouteIds(ids);
  });

  /// A park course's official route carries its source credit in the
  /// course row, not in the description (decisions § 2438). Null until read,
  /// and when the read fails: the credit is auxiliary on this screen (an
  /// export still refuses to go out uncredited, § 2395).
  String? _courseCredit;

  /// The route, under the id it has now: a sync can give one that is not on
  /// the server yet another id while its page is open (decisions § 3435).
  /// Nothing else here reads the widget's own, so no call can name the old id.
  /// It stays under the new one when that is removed elsewhere: the server can
  /// hold another account's route under the old (decisions § 3438).
  cm.Route get _route {
    final given = widget.route;
    if (!widget.isOwner) return given;
    final id = widget.routeStore.currentRouteId(given.id);
    final held = _renamed;
    if (id == given.id) return held ?? given;
    return held?.id == id
        ? held!
        : _renamed = widget.routeStore.currentRoute(given);
  }

  cm.Route? _renamed;
  late String _shownId = _route.id;

  void _onRouteStoreChanged() {
    final id = _route.id;
    if (!mounted || id == _shownId) return;
    setState(() => _shownId = id);
    unawaited(_fetchReviews());
  }

  late bool _isPublic = _route.isPublic;
  bool _followersOnly = false;
  int _shareCount = 0;
  bool _audienceFailed = false;
  late bool _audienceUnread = _audienceReadable;
  late bool _isStarred = _route.isStarred;
  late bool _isOfflinePinned =
      widget.routeStore.isOfflinePinned(_route.id);
  late List<String> _tags = List.from(_route.tags);

  late final OfflineTilePackStore _tilePacks =
      widget.tilePacks ?? OfflineTilePackStore.shared;
  // Mirrors _route.clubId initially so the transfer/detach button
  // can show the current ownership state and `_transferToClub` can
  // refresh it without rebuilding the screen.
  late String? _clubId = _route.clubId;
  bool _transferBusy = false;
  bool _deleteBusy = false;

  // Lazy SocialService — production uses the global Supabase client;
  // tests inject a fake via the constructor.
  late final SocialService _social = widget.social ?? SocialService();
  List<cm.RouteReviewRow> _reviews = [];
  bool _loadingReviews = false;
  bool _reviewsOffline = false;
  double _avgRating = 0;

  bool? _bookmarked;
  bool _bookmarkBusy = false;
  bool _offlinePinBusy = false;

  /// Who was signed in when the page opened. The next account's press would
  /// keep or drop this one's copy (decisions § 3490).
  late final String? _openedBy;
  bool _publicBusy = false;
  bool _starBusy = false;
  bool _watchPushBusy = false;

  /// Whether a paired Apple Watch running the app can take a route push.
  /// Resolved once in [initState] over the native bridge; false on Android
  /// and on an iPhone with no watch, so the menu row never offers a send
  /// that can only fail.
  bool _appleWatchAvailable = false;
  bool _appleWatchPushBusy = false;

  // Waypoints handed to the renderer. For the owner this mirrors
  // _route.waypoints from the row; for non-owners this is the
  // privacy-zone-clipped output of clip_route_for_viewer (decisions
  // §33). Bookmarked / public / club-readable routes the viewer
  // doesn't own would otherwise leak the unclipped polyline through
  // LiveRunMap's plannedRoute prop.
  List<cm.Waypoint> _displayWaypoints = const [];

  /// Whether the page shows the route run from its finish to its start. Held
  /// here and nowhere else: the saved route keeps its own direction.
  bool _reversed = false;
  ({List<cm.Waypoint> of, List<cm.Waypoint> line})? _turned;

  /// [_displayWaypoints] in the direction being shown. Everything on the page
  /// that has a direction, and everything that leaves it, reads this.
  List<cm.Waypoint> get _shownLine {
    if (!_reversed) return _displayWaypoints;
    final held = _turned;
    if (held != null && identical(held.of, _displayWaypoints)) return held.line;
    final line = reverseLine(_displayWaypoints);
    _turned = (of: _displayWaypoints, line: line);
    return line;
  }

  /// The route as shown, with the line this viewer may see.
  cm.Route get _shownRoute =>
      _route.copyWith(waypoints: _shownLine, reversed: _reversed);

  bool get _canReverse => canReverseRoute(
        points: _displayWaypoints.length,
        official: _route.official,
        parkCourse: _parkCourses.known(_route.id)
            ? _parkCourses.isParkCourse(_route.id)
            : null,
      );

  // With no line to draw, LiveRunMap falls back to its live-recording
  // "Waiting for GPS…" state, which is meaningless on a route page. These
  // let the map slot say what actually happened instead.
  bool _lineLoading = true;
  bool _lineFailed = false;

  // Course-marker wiring between RouteMarkersPanel (owns the data) and the
  // LiveRunMap (renders the pins + reports placement / pin taps).
  final GlobalKey<RouteMarkersPanelState> _markersPanelKey = GlobalKey();
  List<MapMarkerPin> _markerPins = const [];
  bool _markerPlacing = false;
  // The map is the first list child and the markers panel sits far below the
  // fold, so "tap the map to place" arrived with no map on screen.
  final ScrollController _scrollController = ScrollController();


  /// 0.0 = start, 1.0 = finish. Drives the route-preview scrubber:
  /// dragging the slider feeds an interpolated lat/lng to the
  /// LiveRunMap as a "runner" pulse marker so the user can preview
  /// the direction + path of the run before they start.
  double _scrubFraction = 0.0;
  /// True while the user has the scrubber thumb under their finger
  /// — controls whether the runner marker is mounted on the map.
  /// Released the thumb → marker fades out so the static route
  /// preview is the default state.
  bool _scrubbing = false;

  bool get _isOwner => widget.isOwner && widget.apiClient?.userId != null;

  // "Describe this route" affordance. The templated description is the
  // always-works baseline (computed locally, no network); Pro users can
  // enhance it into an AI-written paragraph. `_genDescription` holds the
  // generated text (separate from `route.description`, the stored one);
  // `_genSource` tracks whether it came from the model. Only surfaced
  // when the route has no stored description, mirroring web.
  String? _genDescription;
  String? _genSource;
  bool _describing = false;
  bool _describeFailed = false;
  bool _describeConsentRequired = false;
  bool _showUpgradeHint = false;

  @override
  void initState() {
    super.initState();
    _openedBy = widget.routeStore.account;
    widget.routeStore.addListener(_onRouteStoreChanged);
    _shownId = _route.id;
    _fetchReviews();
    _loadBookmarkState();
    _resolveDisplayWaypoints();
    _resolveAppleWatchAvailability();
    unawaited(_loadAudience());
    if (_route.official) {
      unawaited(_parkCourses.check([_route.id]));
      unawaited(_loadCourseCredit());
    }
  }

  bool get _audienceReadable =>
      widget.isOwner && widget.apiClient?.userId != null && !_neverPushed;

  /// Who the owner's route is shared with, for the visibility row (decisions
  /// § 1874). Skipped while the route is only on this device: nobody else can
  /// open it.
  Future<void> _loadAudience() async {
    final api = widget.apiClient;
    if (api == null || !_audienceReadable) return;
    var followersOnly = false;
    var shareCount = 0;
    var failed = false;
    try {
      final on = await api.audienceSharingEnabled().timeout(kBackendLoadTimeout);
      failed = on == null;
      if (on == true) {
        final cols = await api
            .fetchAudienceColumns(ShareableKind.route, _route.id)
            .timeout(kBackendLoadTimeout);
        followersOnly = cols?.followersOnly ?? false;
        shareCount = (await api
                .fetchShares(ShareableKind.route, _route.id)
                .timeout(kBackendLoadTimeout))
            .length;
      }
    } catch (e) {
      failed = true;
      debugPrint('route audience fetch failed: $e');
    }
    if (!mounted) return;
    setState(() {
      _followersOnly = followersOnly;
      _shareCount = shareCount;
      _audienceFailed = failed;
      _audienceUnread = false;
    });
  }

  /// Who can open a route that is not public, or null when that is only its
  /// owner.
  String? _narrowerAudience(AppLocalizations l10n) => _isPublic
      ? null
      : _audienceUnread
      ? l10n.commonLoading
      : switch (audienceOf(
          isPublic: false,
          followersOnly: _followersOnly,
          shareCount: _shareCount,
        )) {
          AudienceLevel.followers => l10n.audienceLevelFollowersHint,
          AudienceLevel.specific => l10n.audienceLevelSpecificHint,
          _ => _audienceFailed ? l10n.audienceLoadFailed : null,
        };

  Future<void> _loadCourseCredit() async {
    final api = widget.apiClient;
    if (api == null) return;
    try {
      final credit = await api.fetchParkCourseCredit(routeId: _route.id);
      if (!mounted || credit == null) return;
      setState(() => _courseCredit = credit);
    } catch (e) {
      debugPrint('fetchParkCourseCredit failed: $e');
    }
  }

  Future<void> _resolveAppleWatchAvailability() async {
    final available = await AppleWatchRouteBridge.isAvailable();
    if (!mounted || !available) return;
    setState(() => _appleWatchAvailable = true);
  }

  @override
  void dispose() {
    widget.routeStore.removeListener(_onRouteStoreChanged);
    _parkCourses.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// Scroll the map back into view. Course-marker placement is driven from
  /// the panel below the fold but happens ON the map, so the instruction is
  /// useless until the map is visible. L4: a scroll failure must not stop the
  /// placement itself.
  void _revealMap() {
    if (!_scrollController.hasClients) return;
    try {
      motionScrollTo(context, _scrollController, 0);
    } catch (e) {
      debugPrint('route detail: reveal map for marker placement failed: $e');
    }
  }

  Future<void> _retryDisplayWaypoints() async {
    setState(() {
      _lineLoading = true;
      _lineFailed = false;
    });
    await _resolveDisplayWaypoints();
  }

  Future<void> _resolveDisplayWaypoints() async {
    final api = widget.apiClient;
    final viewerId = api?.userId;
    final ownerId = _route.userId;
    // Owner / direct-owner-bypass surface keeps the row's waypoints —
    // RPC at render time would round-trip and an outage would blank
    // the owner's own map.
    //
    // **Locally-built routes** carry an empty `userId` until the next
    // SyncService cycle pushes them to the cloud (the `Route`
    // constructor defaults to `userId = ''`). Treat empty-ownerId as
    // "owned by the current viewer" so the user can preview the route
    // they just saved without waiting for sync to land. Without this,
    // opening a freshly-built route shows "Waiting for GPS…" instead
    // of the polyline — the user's report.
    if (viewerId != null && (viewerId == ownerId || ownerId.isEmpty)) {
      setState(() {
        _displayWaypoints = _route.waypoints;
        _lineLoading = false;
      });
      return;
    }
    // Signed-out viewer looking at a locally-built route — same
    // logic, no cloud row to clip against. Use the row waypoints.
    if (viewerId == null && ownerId.isEmpty) {
      setState(() {
        _displayWaypoints = _route.waypoints;
        _lineLoading = false;
      });
      return;
    }
    // Non-owner (incl. anon api == null): fetch clipped output. The
    // helper fails closed — an RPC error renders an empty map rather
    // than fall through to the unclipped row column.
    if (api == null) {
      setState(() {
        _displayWaypoints = const [];
        _lineLoading = false;
      });
      return;
    }
    try {
      final clipped = await api.clipRouteForViewer(_route.id);
      if (!mounted) return;
      setState(() {
        _displayWaypoints = clipped;
        _lineLoading = false;
      });
    } catch (e) {
      debugPrint('clipRouteForViewer failed for ${_route.id}: $e');
      if (mounted) {
        setState(() {
          _displayWaypoints = const [];
          _lineLoading = false;
          _lineFailed = true;
        });
      }
    }
  }

  /// Map the loaded route into the describer's input shape. Endpoints
  /// come from the first/last displayed waypoint so loop detection works
  /// for non-owners too (they get the clipped trace, which still starts
  /// and ends at the route's real endpoints unless a privacy zone
  /// clipped them — in which case point-to-point is the safe default).
  RouteDescriptionInput _describeInput() {
    final wps = _displayWaypoints;
    return RouteDescriptionInput(
      name: _route.name,
      distanceM: _route.distanceMetres,
      elevationM: _route.elevationGainMetres,
      surface: _route.surface,
      start: wps.isNotEmpty ? LatLng(wps.first.lat, wps.first.lng) : null,
      end: wps.length > 1 ? LatLng(wps.last.lat, wps.last.lng) : null,
    );
  }

  /// Build the localised, unit-aware templated description from the
  /// structured parts. The always-works L1 baseline — instant, no
  /// network — and the floor the AI path falls back to. Mirrors web's
  /// `localisedTemplate` (apps/web/src/lib/routes/route_description.ts):
  /// distance + gain run through the unit-aware formatters; every word is
  /// translated via the ARB catalogue.
  String _localisedTemplate(
    RouteDescriptionParts parts,
    String name,
    AppLocalizations l10n,
    DistanceUnit unit,
  ) {
    final shape = switch (parts.shape) {
      RouteShape.loop => l10n.routeDetailDescShapeLoop,
      RouteShape.outAndBack => l10n.routeDetailDescShapeOutAndBack,
      RouteShape.pointToPoint => l10n.routeDetailDescShapePointToPoint,
    };
    final surface = switch (parts.surface) {
      'road' => l10n.routeDetailDescSurfaceRoad,
      'trail' => l10n.routeDetailDescSurfaceTrail,
      'mixed' => l10n.routeDetailDescSurfaceMixed,
      _ => null,
    };
    final distance = UnitFormat.distance(parts.distanceM, unit);
    final sentence = surface != null
        ? l10n.routeDetailDescSentence(name, distance, surface, shape)
        : l10n.routeDetailDescSentenceNoSurface(name, distance, shape);
    if (parts.elevationM > 0) {
      final elevation = switch (parts.elevation) {
        ElevationProfile.flat => l10n.routeDetailDescElevFlat,
        ElevationProfile.rolling => l10n.routeDetailDescElevRolling,
        ElevationProfile.hilly => l10n.routeDetailDescElevHilly,
        ElevationProfile.mountainous => l10n.routeDetailDescElevMountainous,
      };
      final climb = l10n.routeDetailDescClimb(
        UnitFormat.elevation(parts.elevationM, unit),
        elevation,
        UnitFormat.elevation(
            parts.gainPerKm * UnitFormat.distanceToMetres(1, unit) / 1000,
            unit),
        UnitFormat.distanceLabel(unit),
      );
      return '$sentence $climb';
    }
    return '$sentence ${l10n.routeDetailDescFlat}';
  }

  /// Generate a description. Always shows the templated baseline first
  /// (instant, offline), then — for Pro users — asks the server to
  /// enhance it. A free user's request short-circuits to the upgrade
  /// hint without a network call. Any hard failure (network / non-200)
  /// leaves the templated text in place and shows a non-blocking error;
  /// the baseline is never lost. Fail-closed: an unknown Pro state is
  /// treated as not-Pro, so a check failure shows templated-only.
  Future<void> _describe() async {
    if (_describing) return;
    final l10n = AppLocalizations.of(context);
    final unit = widget.preferences.unit;
    final locale = routeDescribeLocaleTag(Localizations.localeOf(context));
    setState(() {
      _describing = true;
      _describeFailed = false;
      _describeConsentRequired = false;
      _showUpgradeHint = false;
    });

    final input = _describeInput();
    final parts = describeRoute(input);
    // L1 baseline: render the localised templated sentence immediately.
    final localised = _localisedTemplate(parts, input.name, l10n, unit);
    setState(() {
      _genDescription = localised;
      _genSource = 'template';
    });

    var isPro = false;
    try {
      isPro = await (widget.checkPro?.call() ??
          widget.apiClient?.isPro() ??
          Future.value(false));
    } catch (e) {
      debugPrint('route_detail: isPro check failed: $e');
      isPro = false;
    }

    if (!isPro) {
      if (mounted) setState(() => _describing = false);
      await _offerUpgrade();
      return;
    }

    try {
      final ai =
          await (widget.describeAi ?? requestAiDescription)(
              input, unit, locale, _route.id);
      if (!mounted) return;
      setState(() {
        _genDescription = shownDescription(localised,
            description: ai.description, source: ai.source);
        _genSource = ai.source;
      });
      if (ai.upgrade) await _offerUpgrade();
    } catch (e) {
      debugPrint('route_detail: requestAiDescription failed: $e');
      // The templated baseline stays on screen either way (L1 must always
      // work). A consent gap is not something a retry fixes, so it gets its
      // own line plus a way to act on it.
      final consent = e is StateError && e.message == kAiDisclosureError;
      if (mounted) {
        setState(() {
          _describeConsentRequired = consent;
          _describeFailed = !consent;
        });
      }
    } finally {
      if (mounted) setState(() => _describing = false);
    }
  }

  /// Names Pro under the description only where the deploy has the perk, as
  /// web's `showUpgradeHint && coachOn` does: with the Coach off there is no
  /// AI description for Pro to unlock (decisions § 3395).
  Future<void> _offerUpgrade() async {
    bool available;
    try {
      available = await (widget.coachAvailableFn ?? fetchCoachAvailable)();
    } catch (e) {
      debugPrint('route_detail: coach capability read failed: $e');
      available = false;
    }
    if (mounted && available) setState(() => _showUpgradeHint = true);
  }

  /// Open the AI disclosure from the fallback notice and, when the runner
  /// accepts, re-run the enhancement they were refused. Nothing here
  /// assumes the write landed — a cancelled or failed dialog resolves null
  /// and the templated baseline simply stays.
  Future<void> _reviewAiDisclosure() async {
    final api = widget.apiClient;
    if (api == null) return;
    final recorded = await showAiDisclosureDialog(context, api);
    if (recorded == null || !mounted) return;
    setState(() => _describeConsentRequired = false);
    await _describe();
  }

  Widget _lineUnavailable(ThemeData theme, AppLocalizations l10n) {
    if (_lineLoading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    // The map's box has a fixed height, and at large text in a long
    // translation the message and its Retry outgrow it (by 35 dp in German at
    // 2x on 320 dp, issue #1374 TO-6), so the message scrolls inside the box
    // rather than overflowing it, and stays centred while it fits.
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _lineFailed ? Icons.cloud_off : Icons.route,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _lineFailed
                        ? l10n.routeDetailLineLoadFailed
                        : l10n.routeDetailLineEmpty,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  if (_lineFailed) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _retryDisplayWaypoints,
                      child: Text(l10n.routeDetailLineRetry),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }


  /// The "Describe this route" surface shown when the route has no
  /// stored description. Before generation: a single button. After: the
  /// generated text, an AI-attribution line (when the model produced it),
  /// the Pro upgrade hint (free users / server upgrade signal), and a
  /// non-blocking error line that never replaces the baseline.
  Widget _describeBlock(ThemeData theme, AppLocalizations l10n) {
    if (_genDescription == null) {
      return Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: _describing ? null : _describe,
          icon: const Icon(Icons.auto_awesome, size: 18),
          label: Text(_describing
              ? l10n.routeDetailDescribing
              : l10n.routeDetailDescribe),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.routeDetailDescriptionHeading,
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _genDescription!,
          style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
        ),
        if (_genSource == 'ai')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.auto_awesome,
                    size: 14, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    l10n.routeDetailAiAttribution,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (_showUpgradeHint)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: ProUpsellLink(message: l10n.routeDetailEnhanceUpgradeHint),
          ),
        if (_describeFailed)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              l10n.routeDetailDescribeFailed,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        if (_describeConsentRequired)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.routeDetailDescribeConsentRequired,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (widget.apiClient != null)
                  TextButton(
                    onPressed: _reviewAiDisclosure,
                    child: Text(l10n.routeDetailReviewDisclosure),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _loadBookmarkState() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null || widget.isOwner) return;
    try {
      final saved = await api.isRouteBookmarked(_route.id);
      if (!mounted) return;
      setState(() => _bookmarked = saved);
    } catch (e) {
      // Best-effort; the toggle still falls through.
      debugPrint('isRouteBookmarked failed for ${_route.id}: $e');
    }
  }

  Future<void> _toggleBookmark() async {
    final api = widget.apiClient;
    if (api == null || _bookmarkBusy) return;
    if (!await ensureSignedIn(context,
        viewerId: api.userId, api: api, onSignedIn: _loadBookmarkState)) {
      return;
    }
    if (!mounted) return;
    final before = _bookmarked ?? false;
    setState(() {
      _bookmarkBusy = true;
      _bookmarked = !before;
    });
    try {
      if (before) {
        await api.unbookmarkRoute(_route.id);
      } else {
        await api.bookmarkRoute(_route.id);
      }
    } catch (e) {
      debugPrint('route detail bookmark failed: $e');
      if (!mounted) return;
      setState(() => _bookmarked = before);
      showTopBanner(
          context, AppLocalizations.of(context).routeDetailBookmarkFailed(friendlyError(AppLocalizations.of(context), e)));
    } finally {
      if (mounted) setState(() => _bookmarkBusy = false);
    }
  }

  Future<void> _fetchReviews() async {
    final api = widget.apiClient;
    if (api == null) return;
    setState(() => _loadingReviews = true);
    try {
      final reviews = await api.getRouteReviews(_route.id);
      if (!mounted) return;
      setState(() {
        _reviews = reviews;
        _avgRating = reviews.isEmpty
            ? 0
            : reviews.map((r) => r.rating).reduce((a, b) => a + b) /
                reviews.length;
        _loadingReviews = false;
      });
    } catch (e) {
      debugPrint('getRouteReviews failed for ${_route.id}: $e');
      if (mounted) {
        setState(() {
          _loadingReviews = false;
          _reviewsOffline = true;
        });
      }
    }
  }

  /// Whether the route is still only on this device, so a change to it is
  /// saved here and goes up with the route itself.
  bool get _neverPushed => widget.routeStore.unsyncedRoutes
      .any((r) => r.id == _route.id);

  /// Whether the server may hold somebody else's route under this id, so a
  /// delete must name the runner's own row (decisions § 3438).
  bool get _mayBeUnsent =>
      _neverPushed || widget.routeStore.syncedOnlyPresumed(_route.id);

  /// Put a change on the stored copy. Once the server has it, failing to write
  /// it here must not read as the change having failed.
  Future<void> _storeEdit({
    bool? isPublic,
    bool? isStarred,
    List<String>? tags,
    required bool pushed,
  }) async {
    try {
      widget.routeStore.requireAccount(_openedBy);
      await widget.routeStore.editRoute(_route.id,
          isPublic: isPublic, isStarred: isStarred, tags: tags, pushed: pushed);
    } catch (e) {
      if (!pushed) rethrow;
      debugPrint('route detail: local copy not updated: $e');
    }
  }

  Future<void> _saveTags(List<String> tags) async {
    widget.routeStore.requireAccount(_openedBy);
    final pushed = !_neverPushed;
    if (pushed) await widget.apiClient!.updateRouteTags(_route.id, tags);
    await _storeEdit(tags: tags, pushed: pushed);
  }

  Future<void> _togglePublic() async {
    // Serialize taps: a rapid on→off→on would otherwise fire overlapping
    // setRoutePublic calls that can land out of order, leaving the server on
    // one value while the UI shows the other.
    if (_publicBusy) return;
    final newValue = !_isPublic;
    setState(() {
      _publicBusy = true;
      _isPublic = newValue;
    });
    try {
      widget.routeStore.requireAccount(_openedBy);
      final api = widget.apiClient;
      final pushed = api != null && api.userId != null && !_neverPushed;
      if (pushed) await api.setRoutePublic(_route.id, newValue);
      await _storeEdit(isPublic: newValue, pushed: pushed);
      // Public clears the followers level on the server.
      if (newValue && mounted) setState(() => _followersOnly = false);
      if (!pushed && mounted) {
        showTopBanner(
          context,
          newValue
              ? AppLocalizations.of(context).routeDetailPublicWillSync
              : AppLocalizations.of(context).routeDetailPrivateWillSync,
        );
      }
    } catch (e) {
      debugPrint('route detail visibility failed: $e');
      if (mounted) {
        setState(() => _isPublic = !newValue);
        showTopBanner(context,
            AppLocalizations.of(context).routeDetailVisibilityFailed(friendlyError(AppLocalizations.of(context), e)));
      }
    } finally {
      if (mounted) setState(() => _publicBusy = false);
    }
  }

  Future<void> _toggleOfflinePin() async {
    // Serialize taps: without this, a rapid pin→unpin→pin races a tile-pack
    // download (kicked on pin) against its own delete (kicked on unpin) for
    // the same route id, which can leave a half-written or orphaned pack.
    if (_offlinePinBusy) return;
    final id = _route.id;
    final next = !_isOfflinePinned;
    final tileUrl = currentTileUrl(context);
    setState(() {
      _offlinePinBusy = true;
      _isOfflinePinned = next;
    });
    try {
      widget.routeStore.requireAccount(_openedBy);
      if (next) {
        // A route from a list of other people's carries no line of its own;
        // the one on the page is the line this viewer may keep.
        await widget.routeStore.keepOffline(_displayWaypoints.isEmpty
            ? _route
            : _route.copyWith(waypoints: _displayWaypoints));
        _downloadTilePack(tileUrl);
      } else {
        await widget.routeStore.unpinOffline(id);
        unawaited(_tilePacks.deletePack(id));
      }
      if (mounted) {
        showTopBanner(
          context,
          next
              ? AppLocalizations.of(context).routeDetailOfflineSaved
              : AppLocalizations.of(context).routeDetailOfflineRemoved,
        );
      }
    } catch (e) {
      debugPrint('route detail offline save failed: $e');
      if (mounted) {
        setState(() => _isOfflinePinned = !next);
        showTopBanner(context, friendlyError(AppLocalizations.of(context), e));
      }
    } finally {
      if (mounted) setState(() => _offlinePinBusy = false);
    }
  }

  /// Says "saved" only for what is saved: not while the map is still coming
  /// down, or when it could not be.
  Widget _offlineSwitch(
    ThemeData theme,
    AppLocalizations l10n,
    AppSemanticColors semantic,
  ) {
    final saved = _isOfflinePinned &&
        !_offlinePinBusy &&
        switch (_tilePacks.progressFor(_route.id).status) {
          OfflinePackStatus.ready || OfflinePackStatus.absent => true,
          _ => false,
        };
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Row(
        children: [
          Icon(
            saved ? Icons.download_done : Icons.download_outlined,
            size: 20,
            color: saved ? semantic.success : theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              saved
                  ? l10n.routeDetailSavedForOffline
                  : l10n.routeDetailSaveForOfflineTitle,
            ),
          ),
        ],
      ),
      subtitle: Text(
        _isOfflinePinned
            ? l10n.routeDetailOfflinePinnedSubtitle
            : l10n.routeDetailOfflineUnpinnedSubtitle,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
      value: _isOfflinePinned,
      onChanged: _offlinePinBusy ? null : (_) => _toggleOfflinePin(),
    );
  }

  /// Where the route starts and which way it goes, in words for whoever cannot
  /// read it off the map, and the choice to run it the other way.
  Widget _directionControl(ThemeData theme, AppLocalizations l10n) {
    final said = Text(
      _reversed
          ? l10n.routeDirectionReversed
          : startFinishShareSpot(line: [
              for (final w in _displayWaypoints) GatePoint(w.lat, w.lng),
            ])
              ? l10n.routeDirectionLoop
              : l10n.routeDirectionOneWay,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_canReverse)
            SwitchListTile(
              key: const Key('route-reverse'),
              contentPadding: EdgeInsets.zero,
              title: Row(
                children: [
                  Icon(Icons.swap_vert,
                      size: 20,
                      color: _reversed
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(child: Text(l10n.routeDirectionReverse)),
                ],
              ),
              subtitle: said,
              value: _reversed,
              // A pin being placed is measured on the line it was started on.
              onChanged: _markerPlacing
                  ? null
                  : (on) => setState(() => _reversed = on),
            )
          else
            said,
          TextButton(
            onPressed: () => openGuide(context, 'follow-a-route'),
            child: Text(l10n.infoTipReadGuide),
          ),
        ],
      ),
    );
  }

  /// Fetch the map for the pinned route in the background. L4: a failed or
  /// partial pack never breaks the pin or the online map (decisions §170).
  void _downloadTilePack(String tileUrl) {
    final wps = _displayWaypoints;
    if (wps.length < 2) return;
    final line = [for (final w in wps) (lat: w.lat, lng: w.lng)];
    unawaited(_tilePacks.downloadPack(_route.id, line, tileUrl));
  }

  Future<void> _toggleStar() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    if (_starBusy) return;
    final newValue = !_isStarred;
    setState(() {
      _starBusy = true;
      _isStarred = newValue;
    });
    try {
      widget.routeStore.requireAccount(_openedBy);
      final pushed = !_neverPushed;
      if (pushed) await api.setRouteStar(_route.id, newValue);
      await _storeEdit(isStarred: newValue, pushed: pushed);
    } catch (e) {
      debugPrint('route detail star failed: $e');
      if (mounted) {
        setState(() => _isStarred = !newValue);
        showTopBanner(
            context, AppLocalizations.of(context).routeDetailStarFailed(friendlyError(AppLocalizations.of(context), e)));
      }
    } finally {
      if (mounted) setState(() => _starBusy = false);
    }
  }

  Future<void> _submitReview() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) {
      showTopBanner(
          context, AppLocalizations.of(context).routeDetailSignInToReview);
      return;
    }

    final reviewer = api.userId;
    final existing = _reviews
        .where((r) => r.userId == reviewer)
        .firstOrNull;
    final draft = await showRouteReviewDialog(
      context,
      initialRating: existing?.rating ?? 4,
      initialComment: existing?.comment,
    );
    if (draft == null) return;

    try {
      if (api.userId != reviewer) throw const ImportAccountChanged();
      await api.upsertRouteReview(
        routeId: _route.id,
        rating: draft.rating,
        comment: draft.comment,
      );
      await _fetchReviews();
    } catch (e) {
      debugPrint('route detail review failed: $e');
      if (mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).routeDetailReviewFailed(friendlyError(AppLocalizations.of(context), e)));
      }
    }
  }

  /// Delete the viewer's own review. Scoped by (route_id, user_id) inside
  /// the client rather than by review id, so the call can't be aimed at
  /// another user's row; the route_reviews delete RLS policy is the hard
  /// gate behind it.
  /// The review has no children and no Storage object, and the delete is
  /// scoped by the table's own `(route_id, user_id)` key rather than by a
  /// passed id — so it takes undo instead of a confirm (decisions § 514). The
  /// deferred mutation is also what keeps the SAME row: a compensating
  /// re-insert would mint a new `id` and a new `created_at`.
  void _deleteOwnReview() {
    final api = widget.apiClient;
    if (api == null) return;

    final l10n = AppLocalizations.of(context);
    final viewerId = api.userId;
    final snapshot = _reviews;
    setState(() => _reviews =
        _reviews.where((r) => r.userId != viewerId).toList(growable: false));
    deferDestructive(
      context,
      DeferredDestruction(
        message: l10n.routeDetailReviewRemoved,
        commit: () => api.deleteRouteReview(_route.id),
        restore: () {
          if (!mounted) return;
          setState(() => _reviews = snapshot);
        },
        onCommitError: (e) {
          debugPrint('route detail review delete failed: $e');
          if (!mounted) return;
          showTopBanner(context,
              l10n.routeDetailReviewDeleteFailed(friendlyError(l10n, e)));
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final semantic = AppSemanticColors.of(context);
    final l10n = AppLocalizations.of(context);
    final unit = widget.preferences.unit;
    final route = _route;
    final narrower = _narrowerAudience(l10n);
    // Hidden when the polyline is empty (clipped-to-empty privacy
    // outcome): nothing meaningful to start.
    final canStartRun = _displayWaypoints.length >= 2;
    final climbM = _reversed
        ? reverseClimbM(route.elevationGainMetres, _displayWaypoints,
            // The row's own line: anyone else's may have a stretch left out.
            whole: identical(_displayWaypoints, route.waypoints))
        : route.elevationGainMetres;
    return DetailPage(
      title: route.name,
      moreTooltip: l10n.commonMore,
      bottomBar: canStartRun
          ? PinnedActionBar(
              child: FilledButton.icon(
                key: const Key('route-detail-start-run'),
                // Hand off through the global notifier (HomeScreen listens and
                // routes into the recorder + pops back to the shell) instead of
                // popping the route back to the caller. The old pop relied on
                // whoever pushed this screen handling the returned route, so
                // Start silently did nothing from any pusher that didn't — the
                // shared-file import landing, a deep push, etc.
                onPressed: () => pendingStartRunWithRoute.value = _shownRoute,
                icon: const Icon(Icons.play_arrow),
                label: Text(l10n.routeDetailStartRun),
              ),
            )
          : null,
      // Share is pinned (it is itself a menu, and menus don't nest); one
      // action earns the remaining slot and the rest fold into the overflow.
      pinned: [
        AppMenuButton(
          key: const ValueKey('route-share-menu'),
          icon: const Icon(Icons.ios_share),
          tooltip: l10n.routeDetailShare,
          actions: [
            // "Share link" is the intuitive send-to-someone path: it
            // hands the public /share/route/[id] URL to the OS share
            // sheet. Shown only when the route is already public or the
            // viewer owns it (an owner's tap flips it public first) —
            // otherwise the link would resolve to nothing for the
            // recipient.
            if (_isPublic || _isOwner)
              AppBarAction(
                icon: const Icon(Icons.link),
                label: l10n.routeDetailShareLink,
                description: l10n.routeDetailShareLinkDescription,
                onPressed: () => _shareLink(context),
              ),
            if ((_isPublic || _isOwner) &&
                widget.apiClient?.userId != null)
              AppBarAction(
                icon: const Icon(Icons.send),
                label: l10n.routeDetailSendToFollower,
                description: l10n.routeDetailSendToFollowerDescription,
                onPressed: () => _sendToFollower(context),
              ),
            AppBarAction(
              icon: const Icon(Icons.image_outlined),
              label: l10n.routeDetailShareAsImage,
              description: l10n.routeDetailShareAsImageDescription,
              onPressed: () => _shareAs(context, 'image'),
            ),
            AppBarAction(
              icon: const Icon(Icons.route),
              label: l10n.routeDetailShareAsGpx,
              description: l10n.routeDetailShareAsGpxDescription,
              onPressed: () => _shareAs(context, 'gpx'),
            ),
            AppBarAction(
              icon: const Icon(Icons.place),
              label: l10n.routeDetailShareAsGpxMarkers,
              description: l10n.routeDetailShareAsGpxMarkersDescription,
              onPressed: () => _shareAs(context, 'gpx_markers'),
            ),
            AppBarAction(
              icon: const Icon(Icons.map_outlined),
              label: l10n.routeDetailShareAsKml,
              description: l10n.routeDetailShareAsKmlDescription,
              onPressed: () => _shareAs(context, 'kml'),
            ),
            // The custom watch is research-tier with no unit in a
            // runner's hands, so this stays behind the loopback-backend
            // rail the Sim Watch link uses rather than promising every
            // user a device that does not exist (decisions §71, §209).
            if (_watchPushAvailable && !_watchPushBusy)
              AppBarAction(
                icon: const Icon(Icons.watch_outlined),
                label: l10n.routeDetailSendToWatch,
                description: l10n.routeDetailSendToWatchDescription,
                onPressed: _sendCourseToWatch,
              ),
            if (_appleWatchAvailable && !_appleWatchPushBusy)
              AppBarAction(
                icon: const Icon(Icons.watch_outlined),
                label: l10n.routeDetailSendToAppleWatch,
                description: l10n.routeDetailSendToAppleWatchDescription,
                onPressed: _sendRouteToAppleWatch,
              ),
          ],
        ),
      ],
      actions: [
        // A viewer who does not own the route came to keep it, so the
        // bookmark leads for them; an owner already has it and reaches
        // for the offline pin before a run instead.
        if (!widget.isOwner &&
            widget.apiClient != null &&
            widget.apiClient!.userId != null)
          AppBarAction(
            icon: Icon(
              (_bookmarked ?? false)
                  ? Icons.bookmark
                  : Icons.bookmark_border,
            ),
            label: (_bookmarked ?? false)
                ? l10n.routeDetailRemoveBookmark
                : l10n.routeDetailBookmarkRoute,
            description: (_bookmarked ?? false)
                ? l10n.routeDetailRemoveBookmarkDescription
                : l10n.routeDetailBookmarkRouteDescription,
            onPressed: _bookmarkBusy ? null : _toggleBookmark,
          ),
        // A private course offers no drive mode, its owner included
        // (course_drive.md gotcha 6).
        if (courseDriveGate && _isPublic && _displayWaypoints.length >= 2)
          AppBarAction(
            icon: const Icon(Icons.directions_car_outlined),
            label: l10n.courseDriveTitle,
            description: l10n.courseDriveDescription,
            onPressed: _openCourseDrive,
          ),
        if (_isOwner)
          AppBarAction(
            icon: Icon(_isStarred ? Icons.star : Icons.star_border),
            iconColor: _isStarred
                ? semantic.crown
                : Theme.of(context).colorScheme.onSurfaceVariant,
            label: _isStarred
                ? l10n.routeDetailUnstarRoute
                : l10n.routeDetailStarForWatch,
            description: _isStarred
                ? l10n.routeDetailUnstarRouteDescription
                : l10n.routeDetailStarForWatchDescription,
            onPressed: _starBusy ? null : _toggleStar,
          ),
        if (_isOwner)
          AppBarAction(
            icon: _transferBusy
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(_clubId == null
                    ? Icons.group_add_outlined
                    : Icons.group),
            label: _clubId == null
                ? l10n.routeDetailTransferToClub
                : l10n.routeDetailManageClub,
            description: _clubId == null
                ? l10n.routeDetailTransferToClubDescription
                : l10n.routeDetailManageClubDescription,
            onPressed: _transferBusy ? null : _transferToClub,
          ),
        if (!widget.isOwner && widget.apiClient != null)
          AppBarAction(
            icon: const Icon(Icons.flag_outlined),
            label: l10n.routeDetailReportRoute,
            destructive: true,
            onPressed: () => showReportSheet(
              context,
              api: widget.apiClient!,
              targetKind: 'route',
              targetId: route.id,
              organiserClubs:
                  _isPublic ? _raceService.fetchMyOrganiserClubs : null,
              targetClubId: _clubId,
            ),
          ),
        if (_isOwner)
          AppBarAction(
            icon: const Icon(Icons.delete_outline),
            label: l10n.routeDetailDeleteRoute,
            destructive: true,
            onPressed: _deleteBusy ? null : () => _confirmDelete(context),
          ),
      ],
      body: LayoutBuilder(
        builder: (context, viewport) => SectionScrollView(
          controller: _scrollController,
          children: [
            // Keep the map alive across the page scroll. A bare list child is
            // disposed once it scrolls past the cache extent, tearing down the
            // FlutterMap + MapController; scrolling back rebuilt it from
            // scratch — a visible tile reload plus a jank spike. Keeping it
            // alive also pauses its pulse ticker while off-screen.
            KeepAliveChild(
              child: SizedBox(
                height: detailMapHeight(viewport.maxHeight),
                child: _displayWaypoints.length < 2
                    ? _lineUnavailable(theme, l10n)
                    : LiveRunMap(
                      track: const [],
                      plannedRoute: _shownLine,
                      showRouteEnds: true,
                      routeArrows: true,
                      offlinePackRouteId: _route.id,
                      followRunner: false,
                      courseMarkers: _markerPins,
                      markerPlacing: _markerPlacing,
                      onMarkerPlace: (wp) =>
                          _markersPanelKey.currentState?.placeAt(wp),
                      onMarkerTap: (id) =>
                          _markersPanelKey.currentState?.selectMarker(id),
                      // Only mount the preview-runner pulse while the user
                      // is actually scrubbing — releasing the thumb fades
                      // back to the static polyline view so the marker
                      // doesn't sit at the start indefinitely after a
                      // single drag.
                      previewPosition: _scrubbing
                          ? interpolateAlongRoute(
                              _shownLine,
                              _scrubFraction,
                            )
                          : null,
                    ),
              ),
            ),
            DetailHero(
              title: route.name,
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
            ),
            // Diagnostic for the "I'm still not seeing the map"
            // user report — when neither `MAPTILER_KEY` nor
            // `TILE_URL_TEMPLATE` is set, the LiveRunMap above renders the
            // polyline on a blank grey backdrop (the tile fetch
            // returns 401 with an empty key). The hint widget
            // surfaces the exact fix-instruction instead of the
            // user having to scroll logs.
            const MissingMapTilesHint(),
            // Route preview scrubber — drag the thumb to see the
            // direction of the run. Hidden when the polyline is too
            // short to interpolate (`< 2` waypoints — clipped-to-
            // empty privacy outcome or a degenerate route).
            if (_displayWaypoints.length >= 2)
              _RoutePreviewScrubber(
                fraction: _scrubFraction,
                totalDistanceM: routeDisplayDistanceM(
                    route.distanceMetres, route.officialDistanceMetres),
                unit: unit,
                onChangeStart: () => setState(() => _scrubbing = true),
                onChanged: (f) => setState(() => _scrubFraction = f),
                onChangeEnd: () => setState(() => _scrubbing = false),
              ),
            if (_displayWaypoints.length >= 2)
              ListenableBuilder(
                listenable: _parkCourses,
                builder: (context, _) => _directionControl(theme, l10n),
              ),

            Padding(
              padding: const EdgeInsets.all(24),
              child: StatGrid(
                cells: [
                  StatTile.large(
                    label: route.officialDistanceMetres != null
                        ? l10n.routeDetailStatOfficialDistance
                        : l10n.routeDetailStatDistance,
                    value: UnitFormat.distanceValue(
                        routeDisplayDistanceM(route.distanceMetres,
                            route.officialDistanceMetres),
                        unit),
                    unit: UnitFormat.distanceLabel(unit),
                  ),
                  if (route.officialDistanceMetres != null)
                    StatTile.large(
                      label: l10n.routeDetailStatMeasured,
                      value: UnitFormat.distanceValue(
                          route.distanceMetres, unit),
                      unit: UnitFormat.distanceLabel(unit),
                    ),
                  if (climbM != null)
                    StatTile.large(
                      label: l10n.routeDetailStatElevation,
                      value: UnitFormat.elevationValue(climbM, unit),
                      unit: UnitFormat.elevationLabel(unit),
                    ),
                  if (_avgRating > 0)
                    StatTile.large(
                      label: l10n.routeDetailStatReviews(_reviews.length),
                      value: formatFixed(_avgRating, 1, activeLocaleTag),
                      unit: '/ 5',
                    )
                ],
              ),
            ),

            // The page's one visibility control and, under it, its one
            // save-offline control: a switch that says its state in words. Both
            // were also icons in the bar, where a globe told nobody how to
            // make a route public. Shown to the owner signed out too:
            // _togglePublic writes locally and queues the sync.
            if (widget.isOwner)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Row(
                    children: [
                      Icon(
                        narrower == null
                            ? visibilityIcon(isPublic: _isPublic)
                            : Icons.group,
                        size: 20,
                        color: _isPublic
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _isPublic
                              ? l10n.routeDetailPublicRoute
                              : narrower == null
                                  ? l10n.routeDetailPrivateRoute
                                  : l10n.audienceTitle,
                        ),
                      ),
                    ],
                  ),
                  subtitle: Text(
                    _isPublic
                        ? l10n.routeDetailPublicSubtitle
                        : narrower ?? l10n.routeDetailPrivateSubtitle,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                  value: _isPublic,
                  onChanged: _publicBusy ? null : (_) => _togglePublic(),
                ),
              ),

            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Column(
                children: [
                  ListenableBuilder(
                    listenable: _tilePacks,
                    builder: (context, _) =>
                        _offlineSwitch(theme, l10n, semantic),
                  ),
                  if (_isOfflinePinned && !_offlinePinBusy)
                    OfflinePackStatusRow(
                      routeId: route.id,
                      line: _displayWaypoints,
                      packs: widget.tilePacks,
                    ),
                ],
              ),
            ),

            if (route.description != null && route.description!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.routeDetailDescriptionHeading,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.5,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      route.description!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                child: _describeBlock(theme, l10n),
              ),
            if (_courseCredit != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                child: Text(
                  _courseCredit!,
                  key: const Key('route-course-credit'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),

            // Surface + run-count + featured metadata. Left-aligned
            // (was centered + orphaned-feeling) and uses the same
            // chip language as the new VerifiedBadge / sync-pill
            // affordances elsewhere.
            if (route.surface != null ||
                route.runCount > 0 ||
                route.featured ||
                route.official)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (route.surface != null)
                      _MetaChip(
                        icon: _surfaceIcon(route.surface!),
                        label: _surfaceLabel(l10n, route.surface!),
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    if (route.runCount > 0)
                      _MetaChip(
                        icon: Icons.directions_run,
                        label: l10n.routeDetailRunCount(route.runCount),
                        color: AppSemanticColors.ofTheme(theme).primaryText,
                      ),
                    if (route.featured)
                      _MetaChip(
                        icon: Icons.star,
                        label: l10n.routeDetailFeatured,
                        color: semantic.crown,
                      ),
                    if (route.official)
                      OfficialRouteBadge(
                        routeId: route.id,
                        lookup: _parkCourses,
                        size: 16,
                      ),
                  ],
                ),
              ),

            // Tags — display + owner-only inline editor.
            _RouteTagsRow(
              route: route,
              isOwner: _isOwner,
              apiClient: widget.apiClient,
              onChange: (next) {
                setState(() => _tags = next);
              },
              save: _saveTags,
              initialTags: _tags,
            ),

            const Divider(),

            // Course markers — aid stations, cutoffs, crew access, etc.
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
              child: ListenableBuilder(
                listenable: widget.routeStore,
                builder: (context, _) => RouteMarkersPanel(
                  key: _markersPanelKey,
                  api: widget.apiClient,
                  routeId: route.id,
                  isOwner: _isOwner,
                  viewerId: widget.apiClient?.userId,
                  routeOwnerId: _route.userId,
                  routeLine: _shownLine,
                  reversed: _reversed,
                  pending: widget.routeStore.pendingMarkersFor(route.id),
                  onServer: !_neverPushed,
                  onPinsChanged: (pins) {
                    if (mounted) setState(() => _markerPins = pins);
                  },
                  onPlacingChanged: (placing) {
                    if (!mounted) return;
                    setState(() => _markerPlacing = placing);
                    if (placing) _revealMap();
                  },
                ),
              ),
            ),
            // The roadbook is a goal-time pacing sheet first and a
            // checkpoint schedule second: with no markers it still projects
            // start → finish. Gating its only entry point on
            // `_markerPins.isNotEmpty` left a runner who had never placed a
            // marker with no way to learn the surface exists. Show it
            // always; disable it only when there is no line to walk.
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  OutlinedButton.icon(
                    onPressed: _displayWaypoints.length < 2
                        ? null
                        : _openRoadbook,
                    icon: const Icon(Icons.table_chart_outlined, size: 18),
                    label:
                        Text(AppLocalizations.of(context).roadbookCrewSheet),
                  ),
                  if (_displayWaypoints.length < 2)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        AppLocalizations.of(context).roadbookNeedsRouteLine,
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                      ),
                    ),
                ],
              ),
            ),

            const Divider(),

            // Segments panel — list segments + leaderboards. Owners
            // can create new ones; cascades drop their efforts.
            if (widget.apiClient != null)
              SegmentsPanel(
                api: widget.apiClient!,
                routeId: route.id,
                routeDistanceM: route.distanceMetres,
                // Any signed-in viewer can add a segment (community
                // contribution); only the owner moderates others' segments.
                canCreate: widget.apiClient?.userId != null,
                isRouteOwner: _isOwner,
                horizontalInset: _sectionInset,
              ),

            const Divider(),

            // Reviews section
            Padding(
              padding:
                  const EdgeInsets.fromLTRB(_sectionInset, 12, _sectionInset, 8),
              // The shared heading, as Segments, Photos and Conditions.
              child: SectionHeader.title(
                label: l10n.routeDetailReviewsHeading,
                trailing: TextButton.icon(
                  onPressed: _submitReview,
                  icon: const Icon(Icons.rate_review, size: 18),
                  label: Text(l10n.routeDetailRate),
                ),
              ),
            ),

            if (_loadingReviews)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else if (_reviews.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
                child: Text(
                  _reviewsOffline
                      ? l10n.routeDetailReviewsOffline
                      : l10n.routeDetailNoReviews,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              ..._reviews.map((review) => ListCard(
                    // The page's 24 dp content inset, as the rows above.
                    margin: const EdgeInsets.symmetric(
                        horizontal: 24, vertical: AppSpace.xs),
                    dense: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            ...List.generate(
                              5,
                              (i) => Icon(
                                i < review.rating
                                    ? Icons.star
                                    : Icons.star_border,
                                size: 16,
                                color: AppSemanticColors.of(context).crown,
                              ),
                            ),
                            // Expanded, not a Spacer: at 320 dp and 2x
                            // the date beside five stars and the flag
                            // button has to wrap rather than overflow.
                            Expanded(
                              child: review.createdAt == null
                                  ? const SizedBox.shrink()
                                  : Text(
                                      formatDateShort(review.createdAt!,
                                          localeToTag(Localizations.localeOf(context))),
                                      textAlign: TextAlign.end,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: theme.colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                            ),
                            if (widget.apiClient?.userId != null)
                              if (widget.apiClient!.userId != review.userId)
                                IconButton(
                                  icon: const Icon(Icons.flag_outlined, size: 16),
                                  tooltip: l10n.routeDetailReportReview,
                                  padding: const EdgeInsets.only(left: 8),
                                  constraints: const BoxConstraints(
                                    minWidth: 48,
                                    minHeight: 48,
                                  ),
                                  color: theme.colorScheme.outline,
                                  onPressed: () => showReportSheet(
                                    context,
                                    api: widget.apiClient!,
                                    targetKind: 'route_review',
                                    targetId: review.id,
                                  ),
                                )
                              else
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 16),
                                  tooltip: l10n.routeDetailDeleteReview,
                                  padding: const EdgeInsets.only(left: 8),
                                  constraints: const BoxConstraints(
                                    minWidth: 48,
                                    minHeight: 48,
                                  ),
                                  color: theme.colorScheme.outline,
                                  onPressed: _deleteOwnReview,
                                ),
                          ],
                        ),
                        if (review.comment != null &&
                            review.comment!.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(review.comment!,
                              style: theme.textTheme.bodySmall),
                        ],
                      ],
                    ),
                  )),

            if (widget.apiClient != null) ...[
              const SizedBox(height: 8),
              // Each section takes the page's content inset (issue #1644):
              // they ran flush to the screen's edges under sections that
              // were inset.
              RoutePhotos(
                key: ValueKey('route-photos-${_route.id}'),
                api: widget.apiClient!,
                routeId: _route.id,
                routeOwnerId: _route.userId,
                padding:
                    const EdgeInsets.symmetric(horizontal: _sectionInset),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: _sectionInset),
                child: RouteConditions(
                  key: ValueKey('route-conditions-${_route.id}'),
                  api: widget.apiClient!,
                  routeId: _route.id,
                  routeOwnerId: _route.userId,
                ),
              ),
              if (_route.clubId != null)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: _sectionInset),
                  child: CourseAlertsSection.route(
                    key: ValueKey('course-alerts-${_route.id}'),
                    service: _raceService,
                    routeId: _route.id,
                    clubId: _route.clubId,
                  ),
                ),
            ],

            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  /// Share the route as a link — the intuitive "send this to a follower"
  /// path. Hands the public `/share/route/[id]` URL to the OS share sheet
  /// (pick WhatsApp / a DM / any app). An owner sharing a still-private
  /// route flips it public first (mirrors web's `handleShare`); the menu
  /// only offers this when the route is public or the viewer owns it, so a
  /// non-owner never shares a dead link.
  Future<void> _shareLink(BuildContext context) async {
    final api = widget.apiClient;
    if (_isOwner &&
        !_isPublic &&
        !_neverPushed &&
        api != null &&
        api.userId != null) {
      // With audience sharing on, Share asks who should see the route; public
      // is one answer of four, never a side effect of the button (decisions
      // § 1879).
      if (await api.audienceSharingEnabled() != false) {
        if (!context.mounted) return;
        final choice = await showAudienceSheet(
          context,
          backend: ApiAudienceBackend(api, ShareableKind.route, _route.id),
        );
        unawaited(_loadAudience());
        if (!context.mounted) return;
        if (choice == AudienceSheetResult.shareLink) {
          await shareTextFrom(context,
              text: audienceLinkUrl(ShareableKind.route, _route.id),
              subject: _route.name);
          return;
        }
        if (choice != AudienceSheetResult.requestPublic) return;
      }
    }
    if (!context.mounted) return;
    if (!await _ensurePublic(context)) return;
    if (!context.mounted) return;
    await shareTextFrom(context,
        text: routeShareUrl(_route.id), subject: _route.name);
  }

  /// Make the route publicly reachable before a link to it goes out. An
  /// already-public route answers true at once. An owner's still-private
  /// route is flipped only after the confirm, because the flip exposes it
  /// (and its start point) to anyone with the link and in Explore; a
  /// cancelled confirm or a failed flip answers false and leaves it private.
  /// Both link affordances come through here, as web's both come through
  /// `runShare` (decisions § 734).
  Future<bool> _ensurePublic(BuildContext context) async {
    final l10n = AppLocalizations.of(context);
    // The server has no page for it yet, and may only take it under another
    // id, so no link goes out.
    if (_isPublic && _neverPushed) {
      showTopBanner(context, l10n.routeDetailPublicWillSync);
      return false;
    }
    if (_isPublic) return true;
    if (!_isOwner) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(l10n.routeDetailShareConfirmTitle),
        content: Text(l10n.routeDetailShareConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.routeDetailCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.routeDetailShareConfirmCta),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return false;
    try {
      widget.routeStore.requireAccount(_openedBy);
      final pushed = !_neverPushed;
      if (pushed) await widget.apiClient!.setRoutePublic(_route.id, true);
      await _storeEdit(isPublic: true, pushed: pushed);
      if (!mounted) return false;
      setState(() {
        _isPublic = true;
        _followersOnly = false;
      });
      if (!pushed) {
        if (context.mounted) {
          showTopBanner(context, l10n.routeDetailPublicWillSync);
        }
        return false;
      }
      if (context.mounted) {
        showTopBanner(context, l10n.routeDetailMadePublicForLink);
      }
      return true;
    } catch (e) {
      if (!mounted) return false;
      if (context.mounted) {
        showTopBanner(context,
            l10n.routeDetailShareLinkFailed(friendlyError(l10n, e)));
      }
      return false;
    }
  }

  /// Send the route to one follower as a direct message carrying the route
  /// attachment. Mirror of web's `handleSendToFollower`: with audience
  /// sharing on, an owner's private route stays private and each send grants
  /// that one person access; otherwise a private route goes through the same
  /// public-flip confirm as Share link, and a cancel leaves it private with
  /// the picker never opened (route_direct_share.md).
  Future<void> _sendToFollower(BuildContext context) async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    var grantAccess = false;
    var shareUrl = routeShareUrl(_route.id);
    if (_isOwner &&
        !_isPublic &&
        !_neverPushed &&
        await api.audienceSharingEnabled() != false) {
      grantAccess = true;
      shareUrl = audienceLinkUrl(ShareableKind.route, _route.id);
    } else {
      if (!context.mounted) return;
      if (!await _ensurePublic(context)) return;
      shareUrl = routeShareUrl(_route.id);
    }
    if (!context.mounted) return;
    final openWith = await showSendRouteSheet(
      context,
      api: api,
      routeId: _route.id,
      shareUrl: shareUrl,
      grantAccess: grantAccess,
    );
    if (grantAccess) unawaited(_loadAudience());
    if (openWith == null || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.messageThread.settings,
        builder: (_) => MessageThreadScreen(
          api: api,
          partnerId: openWith.id,
          partnerName: openWith.displayName,
          partnerAvatarUrl: openWith.avatarUrl,
        ),
      ),
    );
  }

  /// Whether the custom-watch course push is offered at all. See
  /// [RouteDetailScreen.devBackendUrl] for why it is gated.
  bool get _watchPushAvailable =>
      isLocalSupabaseUrl(widget.devBackendUrl ?? maybeDevBackendUrl());

  /// Send this route to the paired custom watch as a `CRS1` breadcrumb course
  /// and, when the route has course markers, the `RBK1` race schedule those
  /// markers imply — the last leg of "generate a loop on the phone, follow it
  /// on the wrist".
  ///
  /// The two ride one action because a schedule without its course is close to
  /// useless: every checkpoint is a distance *along the course*, and the
  /// watch's Roadbook / CutoffEta / Fuel pages all read the along-route
  /// position the loaded course provides. Pushing a schedule alone would arm
  /// pages that can never resolve a position.
  ///
  /// Reads the same clipped polyline the map and the GPX exporter do, so a
  /// non-owner sending a public route to their own watch can't carry the
  /// owner's unclipped trace out through the radio (decisions §33).
  ///
  /// A route too dense for the frame is thinned to fit and the runner is told
  /// by how much; a route that cannot be represented at all is refused with a
  /// reason. Neither path quietly sends a partial course — a breadcrumb that
  /// ends early is a wrong answer the watch has no way to notice. The schedule
  /// half is held to the same bar: an over-cap one is reduced deliberately (see
  /// [watchRoadbookFromRoadbook]) and the runner is told what was dropped, or
  /// refused outright when it can't be reduced honestly.
  /// Reads the same clipped polyline the map does, and the viewer-redacted
  /// markers, so a drive can show no more than the screen (decisions §33).
  void _openCourseDrive() {
    final line = [
      for (final w in _shownLine)
        DrivePoint(w.lat, w.lng, ele: w.elevationMetres),
    ];
    final api = widget.apiClient;
    final shown = _shownRoute;
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: ScreenName.courseDrive.settings,
      builder: (_) => CourseDriveScreen(
        title: _route.name,
        load: () async {
          final rows = api == null
              ? const <cm.RouteMarkerRow>[]
              : await api.fetchRouteMarkers(_route.id);
          return CourseDriveCourse(line: line, markers: [
            for (final m in markersForDirection(shown, rows))
              DriveMarkerInput(
                kind: m.kind,
                label: m.label,
                lat: m.lat,
                lng: m.lng,
                positionM: m.positionM,
                meta: m.meta,
              ),
          ]);
        },
      ),
    ));
  }

  Future<void> _sendCourseToWatch() async {
    if (_watchPushBusy) return;
    final l10n = AppLocalizations.of(context);
    final course = courseFromWaypoints(_shownLine);
    final points = course.points;
    if (points == null) {
      showTopBanner(context, l10n.routeDetailWatchCourseTooShort);
      return;
    }
    setState(() => _watchPushBusy = true);
    try {
      // Shaped before the radio opens: the schedule half may have to ask the
      // runner for a goal time and a start clock, and a modal answered at
      // leisure would otherwise hold a live BLE connection open behind it.
      final roadbook = await _watchRoadbook();
      final schedule = roadbook.schedule;
      if (!mounted) return;
      final client = WatchSyncClient(
        transport: (widget.watchTransportFactory ??
            ReactiveBleWatchTransport.new)(),
        // The push path never delivers a run; the sink is the run-sync half of
        // the same client.
        onRun: (_) async {},
      );
      await client.pushCourse(
        chunkCourse(encodeCourse(points, elevationM: course.elevationM)),
      );

      if (schedule?.checkpoints != null) {
        await client.pushRoadbook(chunkRoadbook(
          encodeRoadbook(schedule!.checkpoints!, schedule.cutoffs!),
        ));
      }
      if (!mounted) return;
      showTopBanner(
          context,
          _watchPushMessage(l10n, course, points.length, schedule,
              markersFailed: roadbook.markersFailed));
    } catch (e) {
      if (!mounted) return;
      // A refusal is not a generic failure: the watch answered, and what it
      // said is that it kept the course it had. `friendlyError` classifies
      // AUTH failures, so routing this through it would report "something
      // went wrong" for the one error whose cause is known exactly.
      showTopBanner(
          context,
          e is WatchPushRejected
              ? l10n.routeDetailWatchPushRejected
              : l10n.routeDetailWatchCourseFailed(friendlyError(l10n, e)));
    } finally {
      if (mounted) setState(() => _watchPushBusy = false);
    }
  }

  /// Send this route to the paired Apple Watch so its `RouteNavigator` has a
  /// line to follow during a wrist-recorded run — the counterpart of
  /// [_sendCourseToWatch] for the watch a runner actually owns.
  ///
  /// Reads the same clipped polyline the map and the GPX exporter do, so a
  /// non-owner sending a public route to their own watch can't carry the
  /// owner's unclipped trace out over Watch Connectivity (decisions §33).
  ///
  /// A route too dense for one push is thinned to fit and the runner is told
  /// by how much; one that can't be represented at all is refused with a
  /// reason. Neither path quietly sends a partial line — the watch would then
  /// call the runner off route against geometry the route does not have.
  Future<void> _sendRouteToAppleWatch() async {
    if (_appleWatchPushBusy) return;
    final l10n = AppLocalizations.of(context);
    final shaped = appleWatchRouteFromWaypoints(_shownLine);
    final points = shaped.points;
    if (points == null) {
      showTopBanner(context, l10n.routeDetailAppleWatchRouteTooShort);
      return;
    }
    setState(() => _appleWatchPushBusy = true);
    try {
      await AppleWatchRouteBridge.push(
        id: _route.id,
        name: _route.name,
        distanceMetres: _route.distanceMetres,
        points: points,
      );
      if (!mounted) return;
      showTopBanner(
        context,
        shaped.simplified
            ? l10n.routeDetailAppleWatchRouteSimplified(
                shaped.sourcePointCount, points.length)
            : l10n.routeDetailAppleWatchRouteSent(points.length),
      );
    } catch (e) {
      if (!mounted) return;
      showTopBanner(context,
          l10n.routeDetailAppleWatchRouteFailed(friendlyError(l10n, e)));
    } finally {
      if (mounted) setState(() => _appleWatchPushBusy = false);
    }
  }

  /// Build the schedule to push alongside the course, or null when this route
  /// has none to build.
  ///
  /// Built from the runner's own [RoadbookPlan] — the same stored record the
  /// crew sheet reads and writes — so the arrivals and cut-off verdicts on the
  /// wrist are the ones on the sheet in the crew's hands. Nothing here invents
  /// a pace: a canned one guarantees the two disagree, and a missing start
  /// clock silently drops every wall-clock cut-off from the push, which on a
  /// race whose barriers are all wall-clock is the entire schedule.
  ///
  /// Fetching markers is an auxiliary step: a failure degrades to a course-only
  /// push (the course still goes) instead of sinking the whole action, and is
  /// reported so the banner does not read as a route with no checkpoints.
  Future<({WatchRoadbookResult? schedule, bool markersFailed})>
      _watchRoadbook() async {
    const none = (schedule: null, markersFailed: false);
    final api = widget.apiClient;
    if (api == null) return none;
    List<cm.RouteMarkerRow> markers;
    try {
      markers = markersForDirection(
          _shownRoute, await api.fetchRouteMarkers(_route.id));
    } catch (e) {
      debugPrint('sendToWatch: fetchRouteMarkers failed: $e');
      return (schedule: null, markersFailed: true);
    }
    if (markers.isEmpty || !mounted) return none;
    final plan = await _roadbookPlan();
    if (plan == null || !mounted) return none;
    final schedule = watchRoadbookFromRoadbook(buildRoadbook(
      [
        for (final w in _shownLine)
          RoadbookWaypoint(lat: w.lat, lng: w.lng, ele: w.elevationMetres),
      ],
      [
        for (final m in markers)
          RoadbookMarker(
              positionM: m.positionM, kind: m.kind, label: m.label, meta: m.meta),
      ],
      goalSeconds: plan.goalSeconds.toDouble(),
      startClockMin: plan.startClockMin?.toDouble(),
      model: plan.model,
    ));
    return (schedule: schedule, markersFailed: false);
  }

  /// This route's stored race plan, asking for one when there is none. A
  /// declined prompt returns null and the caller sends no schedule at all.
  Future<RoadbookPlan?> _roadbookPlan() async {
    final stored = await loadRoadbookPlan(_route.id);
    if (stored != null) return stored;
    if (!mounted) return null;
    final asked = await showRoadbookPlanSheet(
      context,
      distanceMetres: _route.distanceMetres,
    );
    if (asked == null) return null;
    await saveRoadbookPlan(_route.id, asked);
    return asked;
  }

  /// The one thing worth telling the runner about a completed push. Ordered by
  /// what would hurt most to miss: a schedule that could not be sent, then
  /// cut-offs the watch will not know about, then a thinned schedule, then the
  /// clean case.
  String _watchPushMessage(
    AppLocalizations l10n,
    WatchCourseResult course,
    int pointCount,
    WatchRoadbookResult? schedule, {
    bool markersFailed = false,
  }) {
    if (markersFailed) {
      return l10n.routeDetailWatchCourseSentMarkersFailed(pointCount);
    }
    final checkpoints = schedule?.checkpoints;
    if (schedule != null && checkpoints == null) {
      // noSchedule is not worth a warning — it just means the markers carry no
      // positions yet, and the course still landed.
      if (schedule.refusal == WatchRoadbookRefusal.tooManyCutoffs) {
        return l10n.routeDetailWatchScheduleTooManyCutoffs(
            pointCount, schedule.sourceCutoffCount, kMaxRoadbookCutoffs);
      }
    } else if (checkpoints != null) {
      if (schedule!.unresolvedCutoffCount > 0) {
        return l10n.routeDetailWatchScheduleClockCutoffs(
            checkpoints.length, schedule.unresolvedCutoffCount);
      }
      if (schedule.reduced) {
        return l10n.routeDetailWatchScheduleThinned(pointCount,
            schedule.sourceCheckpointCount, checkpoints.length);
      }
      return l10n.routeDetailWatchCourseAndScheduleSent(
          pointCount, checkpoints.length);
    }
    return course.simplified
        ? l10n.routeDetailWatchCourseSimplified(
            course.sourcePointCount, pointCount)
        : l10n.routeDetailWatchCourseSent(pointCount);
  }

  Future<void> _shareAs(BuildContext context, String format) async {
    // Use displayWaypoints (clipped for non-owners) so a non-owner
    // sharing a public route can't leak the unclipped polyline via
    // the GPX/KML exporter.
    final shown = _shownRoute;
    final route = shown.reversed
        ? shown.copyWith(
            name: AppLocalizations.of(context)
                .routeDirectionReversedName(shown.name))
        : shown;
    if (format == 'image') {
      await showRouteShareSheet(
        context,
        route: route,
        preferences: widget.preferences,
      );
      return;
    }
    final withMarkers = format == 'gpx_markers';
    // Fetch the raw course markers on demand so the waypoints land in
    // the export. A failed read is reported rather than shared as a
    // markers-less file named "with markers"; the plain GPX export stays
    // one tap away.
    var markers = <cm.RouteMarkerRow>[];
    if (withMarkers) {
      try {
        markers =
            await widget.apiClient?.fetchRouteMarkers(_route.id) ??
                <cm.RouteMarkerRow>[];
      } catch (e) {
        debugPrint('shareAs gpx_markers: fetchRouteMarkers failed: $e');
        if (context.mounted) {
          showTopBanner(
              context, AppLocalizations.of(context).routeMarkerLoadFailed);
        }
        return;
      }
    }

    // A park course's route carries third-party geometry, so its exported
    // file carries the credit. Park course routes are official routes, so a
    // failed check refuses an official route's export rather than writing it
    // uncredited, and lets any other route export as before (offline too).
    GpxAttribution? attribution;
    try {
      final provenance =
          await widget.apiClient?.fetchRouteCourseProvenance(_route.id);
      if (provenance != null) {
        attribution = courseAttribution(
          provenance.geometrySource,
          parkName: provenance.parkName,
          parkWebsiteUrl: provenance.parkWebsiteUrl,
        );
      }
    } catch (e) {
      debugPrint('shareAs $format: fetchRouteCourseProvenance failed: $e');
      if (_route.official) {
        if (context.mounted) {
          showTopBanner(context,
              AppLocalizations.of(context).routeDetailExportCreditFailed);
        }
        return;
      }
    }

    try {
      final tmp = await getTemporaryDirectory();
      final base = safeFileStem(route.name, 'route');
      final isKml = format == 'kml';

      final fileName = withMarkers
          ? '${base}_with_markers.gpx'
          : '$base.${isKml ? 'kml' : 'gpx'}';
      final file = File('${tmp.path}/$fileName');
      final String contents;
      if (isKml) {
        contents = routeToKml(route, attribution);
      } else if (withMarkers) {
        contents = routeGpxFromRoute(
            route, markersForDirection(route, markers), attribution);
      } else {
        contents = routeToGpx(route, attribution);
      }
      await file.writeAsString(contents);
      if (!context.mounted) return;
      await shareFilesFrom(
        context,
        files: [
          XFile(file.path,
              mimeType: isKml
                  ? 'application/vnd.google-earth.kml+xml'
                  : 'application/gpx+xml')
        ],
        text: route.name,
      );
    } catch (e) {
      if (context.mounted) {
        final l10n = AppLocalizations.of(context);
        showTopBanner(
            context,
            l10n.routeDetailShareFailed(
                format.toUpperCase(), friendlyError(l10n, e)));
      }
    }
  }

  /// Owner-only — open the transfer/detach sheet, then commit the
  /// chosen action via `SocialService.setRouteClub`. Detach is
  /// distinguished from transfer by passing `null` as the new clubId.
  Future<void> _transferToClub() async {
    if (_transferBusy) return;
    setState(() => _transferBusy = true);

    List<ClubView> myClubs;
    try {
      myClubs = await _social.fetchMyClubs().timeout(kBackendLoadTimeout);
    } on TimeoutException {
      if (!mounted) return;
      setState(() => _transferBusy = false);
      showTopBanner(
          context, AppLocalizations.of(context).routeDetailClubsLoadTimeout);
      return;
    } catch (e, s) {
      debugPrint('transferToClub: fetchMyClubs failed: $e\n$s');
      if (!mounted) return;
      setState(() => _transferBusy = false);
      showTopBanner(
          context, AppLocalizations.of(context).routeDetailClubsLoadFailed);
      return;
    }
    if (!mounted) return;

    final eligible = adminClubsForRouteTransfer(myClubs);
    // single-flight: _transferBusy is set before the clubs read and drops a second tap.
    final result = await showModalBottomSheet<TransferRouteResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => RouteTransferClubPicker(
        clubs: eligible,
        currentClubId: _clubId,
      ),
    );
    if (result == null) {
      if (mounted) setState(() => _transferBusy = false);
      return;
    }

    final targetClubId = result.detach ? null : result.clubId;
    if (targetClubId == _clubId) {
      // No-op selection.
      if (mounted) setState(() => _transferBusy = false);
      return;
    }

    try {
      await _social
          .setRouteClub(routeId: _route.id, clubId: targetClubId)
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      setState(() {
        _clubId = targetClubId;
        _transferBusy = false;
      });
      showTopBanner(
        context,
        targetClubId == null
            ? AppLocalizations.of(context).routeDetailDetached
            : AppLocalizations.of(context).routeDetailMovedToClub,
      );
    } catch (e, s) {
      debugPrint('setRouteClub failed: $e\n$s');
      if (!mounted) return;
      setState(() => _transferBusy = false);
      showTopBanner(
          context, AppLocalizations.of(context).routeDetailTransferFailed(friendlyError(AppLocalizations.of(context), e)));
    }
  }

  // Deleting a route cascades its photos, markers and other runners'
  // reviews, bookmarks and segments, none of which a re-insert could bring
  // back, so it takes the confirm and no undo (conventions.md § Destructive
  // actions). [_deleteBusy] spans the impact read, the dialog and the delete,
  // so a second tap cannot open a second dialog or send a second delete.
  Future<void> _confirmDelete(BuildContext context) async {
    if (_deleteBusy) return;
    setState(() => _deleteBusy = true);
    try {
      await _runDelete(context);
    } finally {
      if (mounted) setState(() => _deleteBusy = false);
    }
  }

  /// The sheet stays open over this page while a sync gives the route a new id.
  void _openRoadbook() {
    final (:apiClient, :preferences, :routeStore) = (
      apiClient: widget.apiClient,
      preferences: widget.preferences,
      routeStore: widget.routeStore,
    );
    var route = _shownRoute;
    var line = _shownLine;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.roadbook.settings,
        builder: (_) => ListenableBuilder(
          listenable: routeStore,
          builder: (_, _) {
            if (mounted) {
              route = _shownRoute;
              line = _shownLine;
            }
            return RoadbookScreen(
              route: route,
              waypoints: line,
              api: apiClient,
              preferences: preferences,
            );
          },
        ),
      ),
    );
  }

  /// Whether the account the page was opened under is no longer the one signed
  /// in, said to the runner when it is so: nothing is deleted then.
  bool _deleteRefusedAfterSignOut(BuildContext context) {
    if (_openedBy == null || widget.routeStore.account == _openedBy) {
      return false;
    }
    if (context.mounted) {
      showTopBanner(context, AppLocalizations.of(context).deleteAfterSignOut);
    }
    return true;
  }

  Future<void> _runDelete(BuildContext context) async {
    if (_deleteRefusedAfterSignOut(context)) return;
    final api = widget.apiClient;
    final owner = api?.userId;
    final signedIn = api != null && owner != null;
    var phoneOnly = false;
    final theirs = widget.routeStore.presumedForeign
        .where((r) => r.id == _route.id)
        .firstOrNull;
    if (signedIn && theirs != null) {
      try {
        phoneOnly = !await confirmHeldByNamedOwner(
            api, widget.routeStore, theirs,
            userId: owner);
      } catch (e) {
        debugPrint('who holds route ${theirs.id} is unknown: $e');
        if (!context.mounted) return;
        final l10n = AppLocalizations.of(context);
        showTopBanner(
            context, l10n.routeDetailDeleteFailed(friendlyError(l10n, e)));
        return;
      }
      if (!context.mounted) return;
    }
    RouteDeleteImpact? impact;
    if (signedIn && !_mayBeUnsent) {
      try {
        impact = await api.fetchRouteDeleteImpact(_route.id);
      } catch (e) {
        debugPrint('route_delete_impact failed: $e');
      }
    }
    if (!context.mounted) return;
    final l10n = AppLocalizations.of(context);
    final body = signedIn
        ? routeDeleteConfirmLines(l10n, impact, isPublic: _isPublic).join(' ')
        : l10n.routeDetailDeleteBody;
    // single-flight: _confirmDelete holds _deleteBusy across this whole body.
    final ok = await confirmDestructive(
      context,
      title: l10n.routeDetailDeleteTitle,
      body: body,
      confirmLabel: l10n.routeDetailDelete,
    );
    if (!ok) return;
    // mount-safe: it checks before it shows anything.
    if (_deleteRefusedAfterSignOut(context)) return;
    // Delete the cloud row first — if the API call succeeds, removing
    // the local file can't leave the cloud row dangling. The previous
    // behaviour deleted only the local file, so the next refresh
    // pulled the cloud row back and the route reappeared in the list.
    //
    // When the cloud delete fails (offline / RLS / network), surface
    // the error and KEEP the local file so the user can retry once
    // they're back online. Falls back to local-only delete when the
    // ApiClient isn't available (signed-out / no-Supabase build).
    // One not sent yet has no row to delete; its push may be in the air, so
    // [LocalRouteStore.deleteAsked] has the next sync delete what landed.
    final notSent = _mayBeUnsent;
    if (signedIn && !notSent) {
      try {
        await api.deleteRoute(_route.id);
      } on RouteDeleteRefusedException {
        if (!context.mounted) return;
        showTopBanner(context, AppLocalizations.of(context).routeDetailDeleteNotAllowed);
        return;
      } catch (e) {
        debugPrint('route detail delete failed: $e');
        if (!context.mounted) return;
        showTopBanner(
            context, AppLocalizations.of(context).routeDetailDeleteFailed(friendlyError(AppLocalizations.of(context), e)));
        return;
      }
    }
    final id = _route.id;
    final store = widget.routeStore;
    final left = api?.userId != owner;
    // Gone with its account, or saved since by the next one.
    if (!store.isErased(owner) &&
        !(left && !{'', owner}.contains(store.ownerTag(id)))) {
      final deleted = await store.deleteAsked([id],
          ownerUserId: owner,
          // Sent without the owner's session it may have deleted nothing.
          notAsked: {if (notSent || left) id});
      for (final id in deleted) {
        unawaited(_tilePacks.deletePack(id));
      }
      if (phoneOnly && deleted.isNotEmpty && context.mounted) {
        showTopBanner(context, l10n.routesDeletePhoneOnly(1));
      }
    }
    if (context.mounted) Navigator.pop(context);
  }


  static IconData _surfaceIcon(String surface) {
    switch (surface) {
      case 'trail':
        return Icons.terrain;
      case 'mixed':
        return Icons.alt_route;
      case 'road':
      default:
        return Icons.add_road;
    }
  }

  static String _surfaceLabel(AppLocalizations l10n, String surface) {
    switch (surface) {
      case 'trail':
        return l10n.routeDetailSurfaceTrail;
      case 'mixed':
        return l10n.routeDetailSurfaceMixed;
      case 'road':
      default:
        return l10n.routeDetailSurfaceRoad;
    }
  }
}

/// The confirm's body: the irreversibility sentence, then one line per
/// thing that depends on the route, from `route_delete_impact`. Mirrors web
/// `routeDeleteImpactLines` — other people's things first, then the owner's
/// own content, zero counts saying nothing. Null [impact] means the count
/// failed, which says so rather than implying nothing depends on it.
List<String> routeDeleteConfirmLines(
  AppLocalizations l10n,
  RouteDeleteImpact? impact, {
  required bool isPublic,
}) {
  final lines = <String>[l10n.routeDetailDeleteBody];
  if (isPublic) lines.add(l10n.routeDetailDeleteImpactPublic);
  if (impact == null) {
    lines.add(l10n.routeDetailDeleteImpactUnknown);
    return lines;
  }
  void add(int count, String Function(int) line) {
    if (count > 0) lines.add(line(count));
  }

  add(impact.raceListings, l10n.routeDetailDeleteImpactRaceListings);
  add(impact.events, l10n.routeDetailDeleteImpactEvents);
  add(impact.savedByOthers, l10n.routeDetailDeleteImpactSaved);
  add(impact.shares, l10n.routeDetailDeleteImpactShares);
  add(impact.segmentsByOthers, l10n.routeDetailDeleteImpactSegments);
  add(impact.segmentEffortsByOthers, l10n.routeDetailDeleteImpactEfforts);
  add(impact.reviewsByOthers, l10n.routeDetailDeleteImpactReviews);
  add(impact.conditionsByOthers, l10n.routeDetailDeleteImpactConditions);
  add(impact.linkedRuns, l10n.routeDetailDeleteImpactRuns);
  add(impact.photos, l10n.routeDetailDeleteImpactPhotos);
  add(impact.markers, l10n.routeDetailDeleteImpactMarkers);
  return lines;
}

/// The route as KML. [attribution] becomes the Document description.
String routeToKml(cm.Route route, [GpxAttribution? attribution]) {
  final coords = StringBuffer();
  // A waypoint without finite coordinates is dropped rather than written as
  // `NaN`, which every KML reader refuses; a non-finite elevation is 0.
  for (final w in route.waypoints) {
    if (!w.lat.isFinite || !w.lng.isFinite) continue;
    final ele = w.elevationMetres;
    coords.writeln(
        '          ${w.lng},${w.lat},${ele != null && ele.isFinite ? ele : 0}');
  }

  return '<?xml version="1.0" encoding="UTF-8"?>\n'
      '<kml xmlns="http://www.opengis.net/kml/2.2">\n'
      '  <Document>\n'
      '    <name>${escapeXmlText(route.name)}</name>\n'
      '${attribution != null ? '    <description>${escapeXmlText(attribution.notice)}</description>\n' : ''}'
      '    <Placemark>\n'
      '      <name>${escapeXmlText(route.name)}</name>\n'
      '      <Style>\n'
      '        <LineStyle>\n'
      '          <color>ffff0000</color>\n'
      '          <width>3</width>\n'
      '        </LineStyle>\n'
      '      </Style>\n'
      '      <LineString>\n'
      '        <tessellate>1</tessellate>\n'
      '        <coordinates>\n${coords.toString().trimRight()}\n'
      '        </coordinates>\n'
      '      </LineString>\n'
      '    </Placemark>\n'
      '  </Document>\n'
      '</kml>\n';
}

/// The route as plain GPX. [attribution] lands in `<metadata>`.
String routeToGpx(cm.Route route, [GpxAttribution? attribution]) {
  final buf = StringBuffer();
  buf.writeln('<?xml version="1.0" encoding="UTF-8"?>');
  buf.writeln(
      '<gpx version="1.1" creator="Run" xmlns="http://www.topografix.com/GPX/1/1">');
  buf.writeln('  <metadata>');
  buf.writeln('    <name>${escapeXmlText(route.name)}</name>');
  buf.write(gpxAttributionMetadata(attribution));
  buf.writeln('    <time>${DateTime.now().toUtc().toIso8601String()}</time>');
  buf.writeln('  </metadata>');
  buf.writeln('  <trk>');
  buf.writeln('    <name>${escapeXmlText(route.name)}</name>');
  buf.writeln('    <trkseg>');
  for (final w in route.waypoints) {
    if (!w.lat.isFinite || !w.lng.isFinite) continue;
    buf.write('      <trkpt lat="${w.lat}" lon="${w.lng}">');
    final ele = w.elevationMetres;
    if (ele != null && ele.isFinite) {
      buf.write('<ele>$ele</ele>');
    }
    buf.writeln('</trkpt>');
  }
  buf.writeln('    </trkseg>');
  buf.writeln('  </trk>');
  buf.writeln('</gpx>');
  return buf.toString();
}

/// Build the course-waypoint GPX for a route: the (privacy-clipped) line
/// plus one `<wpt>` per course marker. Pure composition over
/// `toRouteGpxWithMarkers` so the share path stays testable without file
/// IO. `[lng, lat]` order matches the shared emitter.
String routeGpxFromRoute(
  cm.Route route,
  List<cm.RouteMarkerRow> markers, [
  GpxAttribution? attribution,
]) {
  final coordinates = <List<double>>[];
  final elevations = <double>[];
  for (final w in route.waypoints) {
    coordinates.add([w.lng, w.lat]);
    elevations.add((w.elevationMetres ?? 0).toDouble());
  }
  final gpxMarkers = markers
      .map((m) => RouteGpxMarker(
            label: m.label,
            lat: m.lat,
            lng: m.lng,
            kind: m.kind,
            meta: m.meta is Map
                ? (m.meta as Map).cast<String, dynamic>()
                : <String, dynamic>{},
          ))
      .toList();
  return toRouteGpxWithMarkers(
      route.name, coordinates, elevations, gpxMarkers, attribution);
}

/// Horizontal scrubber for previewing a route's direction. Hosted
/// just below the static map view on `RouteDetailScreen`: drag the
/// thumb from left (start) to right (finish) and the `LiveRunMap`
/// renders a pulsing runner marker at the interpolated position
/// along the polyline.
///
/// Self-contained — owns no map state; emits a 0..1 [fraction] up
/// to the parent which interpolates the lat/lng via
/// [interpolateAlongRoute] and passes it to the map. Three
/// callbacks (`onChangeStart` / `onChanged` / `onChangeEnd`) mirror
/// Material's [Slider] so the parent can mount the runner marker
/// only while the user is actively dragging (fade-back behaviour).
class _RoutePreviewScrubber extends StatelessWidget {
  final double fraction;
  final double totalDistanceM;
  final DistanceUnit unit;
  final VoidCallback onChangeStart;
  final ValueChanged<double> onChanged;
  final VoidCallback onChangeEnd;

  const _RoutePreviewScrubber({
    required this.fraction,
    required this.totalDistanceM,
    required this.unit,
    required this.onChangeStart,
    required this.onChanged,
    required this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final reachedM = totalDistanceM * fraction;
    final reachedLabel =
        UnitFormat.distance(reachedM, unit);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // "Preview" names the slider, and the slider reads its position as
          // a distance in the runner's unit, never Slider's bare percentage.
          // The readout beside the name is the same value, so it is not read
          // twice.
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.directions_run,
                      size: 16,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        l10n.routeDetailPreview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    // Live distance readout — updates as the user drags.
                    // Gives feedback in distance terms rather than raw
                    // percentage so the runner knows "I'm 2.3 km in" not
                    // "I'm at 43%".
                    ExcludeSemantics(
                      child: Text(
                        reachedLabel,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: fraction.clamp(0.0, 1.0),
                  min: 0.0,
                  max: 1.0,
                  semanticFormatterCallback: (v) =>
                      UnitFormat.distance(totalDistanceM * v, unit),
                  onChangeStart: (_) => onChangeStart(),
                  onChanged: onChanged,
                  onChangeEnd: (_) => onChangeEnd(),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    l10n.routeDetailPreviewStart,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Flexible(
                  child: Text(
                    l10n.routeDetailPreviewFinish,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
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

/// Compact icon + label pill used by the surface / run-count /
/// featured metadata row. Same visual language as the routes-list
/// badges (Will-sync / Public) so the two surfaces read as one
/// design system.
class _MetaChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  const _MetaChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return StatusPill(
      label: label,
      foreground: color,
      fill: color.withValues(alpha: 0.10),
      outline: color.withValues(alpha: 0.20),
      icon: icon,
    );
  }
}


class _RouteTagsRow extends StatefulWidget {
  final cm.Route route;
  final bool isOwner;
  final ApiClient? apiClient;
  final List<String> initialTags;
  final void Function(List<String>) onChange;
  final Future<void> Function(List<String>) save;

  const _RouteTagsRow({
    required this.save,
    required this.route,
    required this.isOwner,
    required this.apiClient,
    required this.initialTags,
    required this.onChange,
  });

  @override
  State<_RouteTagsRow> createState() => _RouteTagsRowState();
}

class _RouteTagsRowState extends State<_RouteTagsRow> {
  late List<String> _tags = List.from(widget.initialTags);
  final _controller = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final api = widget.apiClient;
    if (api == null) return;
    final t = _controller.text.trim().toLowerCase();
    if (t.isEmpty || _tags.contains(t)) { _controller.clear(); return; }
    if (refuseTooLong(context, [_controller])) return;
    final next = [..._tags, t];
    setState(() { _saving = true; });
    try {
      await widget.save(next);
      if (!mounted) return;
      setState(() { _tags = next; _saving = false; _controller.clear(); });
      widget.onChange(next);
    } catch (e) {
      debugPrint('route detail tag save failed: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      showTopBanner(
          context, AppLocalizations.of(context).routeDetailTagSaveFailed(friendlyError(AppLocalizations.of(context), e)));
    }
  }

  Future<void> _remove(String tag) async {
    final api = widget.apiClient;
    if (api == null) return;
    final next = _tags.where((t) => t != tag).toList();
    setState(() { _saving = true; });
    try {
      await widget.save(next);
      if (!mounted) return;
      setState(() { _tags = next; _saving = false; });
      widget.onChange(next);
    } catch (e) {
      debugPrint('updateRouteTags (remove) failed: $e');
      if (!mounted) return;
      setState(() => _saving = false);
      showTopBanner(
          context, AppLocalizations.of(context).routeDetailTagRemoveFailed(friendlyError(AppLocalizations.of(context), e)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_tags.isEmpty && !widget.isOwner) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 6,
        runSpacing: 0,
        children: [
          // The delete "x" is the only way to remove a tag, so the chip keeps
          // a padded 48 dp target (#1374 A11Y-15).
          for (final t in _tags)
            wrappingChip(
              context,
              label: t,
              labelStyle: theme.textTheme.labelMedium,
              onDeleted: widget.isOwner && !_saving ? () => _remove(t) : null,
            ),
          if (widget.isOwner)
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 120),
              child: IntrinsicWidth(
                child: TextField(
                  controller: _controller,
                  buildCounter:
                      charLimitCounter(_controller, 24, onlyOver: true),
                  enabled: !_saving,
                  style: theme.textTheme.bodySmall,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _add(),
                  decoration: InputDecoration(
                    hintText: AppLocalizations.of(context).routeDetailAddTagHint,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide: BorderSide(color: theme.colorScheme.outline),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Pop result for the route transfer picker. `detach` means "move
/// back to personal" (the parent passes `clubId: null` to
/// `setRouteClub`); otherwise `clubId` is the destination club's id.
@visibleForTesting
class TransferRouteResult {
  final bool detach;
  final String? clubId;
  const TransferRouteResult.transfer(this.clubId) : detach = false;
  const TransferRouteResult.detach()
      : detach = true,
        clubId = null;
}

/// Modal that lists the viewer's admin-able clubs + a "Detach to
/// personal" option (when the route is currently owned by a club).
/// Pops `null` on cancel, a `TransferRouteResult.detach()` on
/// detach, or `TransferRouteResult.transfer(clubId)` on a club tap.
class RouteTransferClubPicker extends StatelessWidget {
  final List<ClubView> clubs;
  final String? currentClubId;
  const RouteTransferClubPicker({
    super.key,
    required this.clubs,
    this.currentClubId,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return SheetScaffold(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      title: Text(
        currentClubId == null
            ? l10n.routeDetailTransferDialogTitle
            : l10n.routeDetailManageClubTitle,
      ),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            currentClubId == null
                ? l10n.routeDetailTransferDialogBody
                : l10n.routeDetailManageClubBody,
            style: muted,
          ),
          const SizedBox(height: 12),
          if (currentClubId != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.person),
              title: Text(l10n.routeDetailDetachToPersonal),
              subtitle: Text(l10n.routeDetailDetachSubtitle, style: muted),
              onTap: () =>
                  Navigator.pop(context, const TransferRouteResult.detach()),
            ),
          if (clubs.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                l10n.routeDetailNoAdminClubs,
                style: theme.textTheme.bodyMedium,
              ),
            )
          else
            for (final c in clubs)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.group),
                title: Text(c.row.name),
                subtitle: Text(
                  c.row.id == currentClubId
                      ? l10n.routeDetailCurrentClub
                      : l10n.routeDetailClubMemberCount(
                          c.row.locationLabel ?? c.row.slug, c.memberCount),
                  style: muted,
                ),
                trailing: c.row.id == currentClubId
                    ? const Icon(Icons.check, size: 18)
                    : const Icon(Icons.chevron_right),
                onTap: c.row.id == currentClubId
                    ? null
                    : () => Navigator.pop(
                          context,
                          TransferRouteResult.transfer(c.row.id),
                        ),
              ),
        ],
      ),
      actions: Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.routeDetailCancel),
        ),
      ),
    );
  }
}
