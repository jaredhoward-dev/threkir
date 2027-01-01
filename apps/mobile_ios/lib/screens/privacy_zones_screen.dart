import 'dart:async';
import 'dart:math' as math;

import 'package:api_client/api_client.dart'
    show SettingsNotAppliedException, zonesChanged, zonesFromKey;
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        ListSkeleton,
        MapBarTitle,
        MapFirstPage,
        MapRoundButton,
        ReaderPlaceDot,
        SkeletonBlock;

import '../auth_error.dart';
import '../backend_timeout.dart';
import '../geocoding.dart';
import '../l10n/gen/app_localizations.dart';
import '../map_zoom_step.dart';
import '../privacy.dart';
import '../quiet_location.dart';
import '../settings_sync.dart';
import '../widgets/confirm_discard.dart';
import '../widgets/error_state.dart';
import '../widgets/live_run_map.dart'
    show
        basemapTileLayer,
        basemapVoidColour,
        currentBasemapIsDark,
        currentTileUrl;
import '../widgets/locate_problem.dart';
import '../widgets/map_attribution.dart';
import '../widgets/top_banner.dart';
import '../widgets/place_search_panel.dart';
import '../widgets/confirm_destructive.dart';

/// Settings → Privacy zones: tap-to-add geofences clipped from the
/// start and end of any public-surface track. Mirrors the web
/// PrivacyZonePicker. Persisted on `user_settings.prefs.privacy_zones`.
///
/// On open the map centres on the user's location (so it doesn't sit on a
/// far-away default where self-hosted tiles may not cover) unless zones
/// already exist, and offers a place-search field + Locate-me FAB — the
/// same affordances the route builder and discovery map carry.
class PrivacyZonesScreen extends StatefulWidget {
  final SettingsSyncService settingsSync;

  /// Test seam — replays canned geocoding responses (see geocoding.dart).
  final GeocodingFetcher? geocodingFetcher;

  /// Test seam — stubs the platform `Geolocator` so the Locate FAB +
  /// open-centring can be exercised without the platform channel.
  final Future<Position> Function()? locateFn;

  const PrivacyZonesScreen({
    super.key,
    required this.settingsSync,
    this.geocodingFetcher,
    this.locateFn,
  });

  @override
  State<PrivacyZonesScreen> createState() => _PrivacyZonesScreenState();
}

class _PrivacyZonesScreenState extends State<PrivacyZonesScreen> {
  List<PrivacyZone> _zones = [];
  // Save replaces the whole list, so nothing can be drawn or saved over zones
  // that were never read.
  bool _zonesRead = false;
  bool _readFailed = false;
  // The list [_zones] was edited from: a save sends both, so the server
  // changes only the zones edited here.
  List<PrivacyZone> _from = [];
  // Web's default, inside the 100-1000 m range both platforms offer.
  double _draftRadius = 250;
  // Zones saved under the floor when this app offered 50 m, read as the
  // floor: what the server enforces, and what the editor says it did.
  int _raisedToFloor = 0;
  final _mapController = MapController();
  bool _saving = false;
  // Zones are edited in memory and only persisted on Save; a swipe/back
  // before Save silently dropped drawn zones, so guard the exit.
  bool _dirty = false;
  // The last save is queued on this phone: the server still clips by the
  // zones it had before.
  bool _onPhoneOnly = false;
  // Why the last save did not store the list on screen, until the next save.
  String? _saveFailure;

  final _searchCtl = TextEditingController();
  List<PlaceResult> _searchResults = const [];
  // Held apart from an empty result set so the dropdown can say the
  // search FAILED rather than claim the place does not exist.
  bool _searchUnavailable = false;
  bool _searchOpen = false;
  Timer? _searchDebounce;

  LatLng? _userLatLng;

  /// Why Locate could not place the reader, shown under the map (never a
  /// toast over it), with Open settings when the refusal is permanent.
  LocateProblem? _locateProblem;
  bool _mapReady = false;
  bool _centeredOnce = false;

  String get _maptilerKey {
    // Defensive read — `dotenv.env` throws NotInitializedError if the
    // screen is reached before the env loads (and in widget tests). The
    // empty key just routes searchPlaces through the Nominatim fallback.
    try {
      return dotenv.env['MAPTILER_KEY'] ?? '';
    } catch (_) {
      return '';
    }
  }

  @override
  void initState() {
    super.initState();
    if (_zonesKnown) {
      _loadZones();
    } else {
      unawaited(_readZones());
    }
    _onPhoneOnly = _zonesQueued();
    widget.settingsSync.addListener(_onSync);
    unawaited(_backgroundLocate());
  }

  bool get _zonesKnown =>
      widget.settingsSync.service?.isUniversalKnown(privacyZonesKey) ?? false;

  Future<void> _readZones() async {
    if (_readFailed) setState(() => _readFailed = false);
    try {
      await widget.settingsSync.reloadedService().timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('[PrivacyZonesScreen] zones not read: $e');
    }
    if (!mounted || _zonesRead) return;
    setState(() {
      if (_zonesKnown) {
        _loadZones();
      } else {
        _readFailed = true;
      }
    });
  }

  bool _zonesQueued() =>
      widget.settingsSync.service?.isUniversalQueued(privacyZonesKey) ?? false;

  void _onSync() {
    if (!mounted) return;
    if (!_zonesRead) {
      if (_zonesKnown) setState(_loadZones);
      return;
    }
    if (_saving || !_zonesKnown) return;
    setState(() {
      if (!_zonesQueued()) _onPhoneOnly = false;
      // What waited has been sent, or another device changed the zones. Ones
      // edited here stay: the save merges them into what the server holds.
      if (!_dirty) _loadZones();
    });
  }

  @override
  void dispose() {
    widget.settingsSync.removeListener(_onSync);
    _searchDebounce?.cancel();
    _searchCtl.dispose();
    super.dispose();
  }

  void _loadZones() {
    _zonesRead = true;
    _readFailed = false;
    final raw = widget.settingsSync.service?.effective<List<dynamic>>(
      privacyZonesKey,
      fallback: const <dynamic>[],
    );
    if (raw != null) {
      final stored = raw
          .whereType<Map<String, dynamic>>()
          .map(PrivacyZone.fromJson)
          .toList();
      _raisedToFloor = stored
          .where((z) => effectiveZoneRadius(z) != z.radiusM)
          .length;
      _zones = _from = [
        for (final z in stored)
          PrivacyZone(lat: z.lat, lng: z.lng, radiusM: effectiveZoneRadius(z)),
      ];
    }
  }

  static List<Map<String, dynamic>> _stored(List<PrivacyZone> zones) =>
      [for (final z in zones) z.toJson()];

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final s = widget.settingsSync.service;
    if (s == null) {
      setState(() => _saveFailure =
          l10n.privacyZonesSaveFailed(l10n.authErrorNotSignedIn));
      return;
    }
    setState(() {
      _saving = true;
      _saveFailure = null;
    });
    var earlierListStored = false;
    var sent = _zones;
    try {
      while (true) {
        // Every edit replaces the list, so a later one is a different object.
        sent = _zones;
        await s.updateUniversal({
          privacyZonesKey: _stored(sent),
          zonesFromKey: _stored(_from),
        });
        _from = sent;
        if (!mounted) return;
        if (identical(_zones, sent)) break;
        earlierListStored = true;
      }
      _dirty = false;
      _loadZones();
      _onPhoneOnly = s.isUniversalQueued(privacyZonesKey);
      // Queued is said by the line under Save, which stays.
      if (!_onPhoneOnly) showTopBanner(context, l10n.privacyZonesSaved);
    } catch (e) {
      debugPrint('[PrivacyZonesScreen] save failed: $e');
      if (!mounted) return;
      if (e is SettingsNotAppliedException) {
        final drawn = _zones;
        _loadZones();
        _onPhoneOnly = _zonesQueued();
        if (identical(drawn, sent)) {
          _dirty = false;
        } else {
          // Changed while the save was out: that stays, over what the server
          // holds.
          _zones = [
            for (final z in zonesChanged(
                _stored(_from), _stored(sent), _stored(drawn)))
              PrivacyZone.fromJson((z as Map).cast<String, dynamic>()),
          ];
        }
      }
      final why = friendlyError(l10n, e);
      _saveFailure = earlierListStored
          ? l10n.privacyZonesLatestChangeNotSaved(why)
          : l10n.privacyZonesSaveFailed(why);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _addZoneAt(LatLng tap) {
    setState(() {
      _dirty = true;
      _zones = [
        ..._zones,
        PrivacyZone(
          lat: tap.latitude,
          lng: tap.longitude,
          radiusM: _draftRadius,
        ),
      ];
    });
  }

  // A privacy zone hides tracks near a sensitive place (home/work) on public
  // shares, so removing one — or clearing all — confirms first.
  Future<void> _confirmRemoveZone(int index) async {
    final l10n = AppLocalizations.of(context);
    // Found again after the question: the list can change while it is asked.
    final asked = _zones[index];
    final ok = await confirmDestructive(
      context,
      title: l10n.privacyZonesRemoveTitle,
      body: l10n.privacyZonesRemoveBody,
      confirmLabel: l10n.privacyZonesRemoveSemantics,
    );
    if (ok && mounted) {
      setState(() {
        final at = _zones.indexWhere((z) => _same(z, asked));
        if (at == -1) return;
        _dirty = true;
        _zones = [..._zones]..removeAt(at);
      });
    }
  }

  static bool _same(PrivacyZone a, PrivacyZone b) =>
      a.lat == b.lat && a.lng == b.lng && a.radiusM == b.radiusM;

  Future<void> _confirmClearAll() async {
    final l10n = AppLocalizations.of(context);
    final asked = _zones;
    final ok = await confirmDestructive(
      context,
      title: l10n.privacyZonesClearAllTitle,
      body: l10n.privacyZonesClearAllBody,
      confirmLabel: l10n.privacyZonesClearAll,
    );
    if (ok && mounted) {
      setState(() {
        _dirty = true;
        _zones = [
          for (final z in _zones)
            if (!asked.any((a) => _same(a, z))) z,
        ];
      });
    }
  }

  // ── Location ─────────────────────────────────────────────────────────

  /// One-shot startup fix. Centres the map on the user only on first open
  /// and only when there are no zones to keep in view.
  Future<void> _backgroundLocate() async {
    if (widget.locateFn != null) {
      try {
        _applyFix(await widget.locateFn!());
      } catch (e) {
        debugPrint('privacy_zones: test locateFn fix failed: $e');
      }
      return;
    }
    // Silent when there is no fix — the FAB is the user-initiated retry.
    await for (final pos in quietPositionFixes()) {
      _applyFix(pos);
    }
  }

  void _applyFix(Position pos) {
    if (!mounted) return;
    final ll = LatLng(pos.latitude, pos.longitude);
    setState(() => _userLatLng = ll);
    if (_mapReady && !_centeredOnce && _zones.isEmpty) {
      _centeredOnce = true;
      _mapController.move(ll, 14);
    }
  }

  Future<void> _locate() async {
    try {
      final pos = widget.locateFn != null
          ? await widget.locateFn!()
          : await locateForBrowse();
      if (!mounted) return;
      final ll = LatLng(pos.latitude, pos.longitude);
      _centeredOnce = true;
      setState(() {
        _userLatLng = ll;
        _locateProblem = null;
      });
      // Never out: a closer view keeps its zoom, as Explore's locate does.
      _mapController.move(ll, math.max(_mapController.camera.zoom, 15));
    } catch (e) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      setState(() => _locateProblem = LocateProblem.from(l10n, e));
    }
  }

  void _zoomBy(double delta) {
    if (!_mapReady) return;
    _centeredOnce = true;
    final camera = _mapController.camera;
    _mapController.move(camera.center, mapZoomStep(camera, delta));
  }

  // ── Place search ─────────────────────────────────────────────────────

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
    _searchDebounce = Timer(
      const Duration(milliseconds: 300),
      () => _runPlaceSearch(query),
    );
  }

  Future<void> _runPlaceSearch(String query) async {
    final outcome = await searchPlaces(
      query,
      apiKey: _maptilerKey,
      fetcher: widget.geocodingFetcher,
    );
    if (!mounted) return;
    setState(() {
      _searchResults = outcome.results;
      _searchUnavailable = outcome.isUnavailable;
      // Open on an empty result set too: a provider that matched nothing
      // must say so rather than leave the runner staring at a map that
      // did not react.
      _searchOpen = true;
    });
  }

  void _onSearchResultTap(PlaceResult r) {
    _centeredOnce = true;
    _mapController.move(LatLng(r.lat, r.lng), 14);
    FocusManager.instance.primaryFocus?.unfocus();
    _searchCtl.clear();
    setState(() {
      _searchResults = const [];
      _searchUnavailable = false;
      _searchOpen = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final appBar = AppBar(title: MapBarTitle(l10n.privacyZonesTitle));
    if (!_zonesRead) {
      return MapFirstPage(
        appBar: appBar,
        map: _readFailed
            ? const SizedBox.expand()
            : const SkeletonBlock(height: double.infinity, radius: 0),
        panel: _readFailed
            ? AppErrorState(
                message: l10n.profileSectionError,
                onRetry: _readZones,
              )
            : ListSkeleton.section(
                label: l10n.commonLoading,
                rows: 1,
                hasLeading: false,
              ),
      );
    }
    final darkBasemap = currentBasemapIsDark(context);
    final saveFailure = _saveFailure;
    final status = _saving
        ? null
        : saveFailure ??
            (_dirty
                ? l10n.privacyZonesUnsaved
                : _onPhoneOnly
                    ? l10n.privacyZonesSavedOnPhone
                    : null);
    final initial = _zones.isNotEmpty
        ? LatLng(_zones.first.lat, _zones.first.lng)
        : (_userLatLng ??
              const LatLng(51.5074, -0.1278)); // London-ish fallback

    return DiscardGuard(
      isDirty: () => _dirty,
      isBusy: () => _saving,
      confirmBody: l10n.privacyZonesDiscardBody,
      // Locate me is a map control above the zone count, not a Scaffold FAB:
      // as one it sat on the footer and covered Clear all (issue #1374 IK-3).
      child: MapFirstPage(
        appBar: appBar,
        header: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                l10n.privacyZonesHint,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (_raisedToFloor > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Text(
                  l10n.privacyZonesRaisedToFloor(
                    _raisedToFloor,
                    privacyZoneMinRadiusM.round(),
                  ),
                  key: const ValueKey('privacy-zones-raised-to-floor'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: TextField(
                controller: _searchCtl,
                onChanged: _onSearchChanged,
                decoration: InputDecoration(
                  hintText: l10n.privacyZonesSearchHint,
                  prefixIcon: const Icon(Icons.search, size: 20),
                  isDense: true,
                ),
              ),
            ),
            // The label and value share a line over a full-width slider:
            // all three on one row left the slider no width at 2x text on a
            // 320 dp phone, and the row overflowed.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.privacyZonesRadius,
                      style: theme.textTheme.labelLarge,
                    ),
                  ),
                  // The slider below reads the same value in metres.
                  ExcludeSemantics(
                    child: Text(
                      l10n.privacyZonesRadiusMeters(_draftRadius.round()),
                    ),
                  ),
                ],
              ),
            ),
            // One node named "Radius" whose value is read in metres, not as
            // Slider's default percentage (issue #1374 A11Y-4).
            MergeSemantics(
              // semantics-children: merged with the slider, which reads its value in metres
              child: Semantics(
                label: l10n.privacyZonesRadius,
                child: Slider(
                  min: privacyZoneMinRadiusM,
                  max: privacyZoneMaxRadiusM,
                  divisions: 18,
                  value: _draftRadius,
                  label: l10n.privacyZonesRadiusMeters(_draftRadius.round()),
                  semanticFormatterCallback: (v) =>
                      l10n.privacyZonesRadiusMeters(v.round()),
                  onChanged: (v) => setState(() => _draftRadius = v),
                ),
              ),
            ),
          ],
        ),
        map: FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            backgroundColor: basemapVoidColour(darkBasemap: darkBasemap),
            initialCenter: initial,
            initialZoom: 14,
            // North-up: the control stack has no compass.
            interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
            ),
            onMapReady: () {
              _mapReady = true;
              if (_userLatLng != null && !_centeredOnce && _zones.isEmpty) {
                _centeredOnce = true;
                _mapController.move(_userLatLng!, 14);
              }
            },
            onPositionChanged: (pos, hasGesture) {
              if (hasGesture) _centeredOnce = true;
            },
            onTap: (_, latlng) => _addZoneAt(latlng),
          ),
          children: [
            // Honours TILE_URL_TEMPLATE → MAPTILER_KEY → OSM in
            // that order, matching every other map surface in
            // the app. Hardcoded OSM pre-May-2026 made the
            // privacy-zones picker the only map that worked on
            // a Protomaps-only dev setup, which masked the
            // resolveTileUrl regression.
            basemapTileLayer(urlTemplate: currentTileUrl(context)),
            CircleLayer(
              circles: [
                for (final z in _zones)
                  CircleMarker(
                    point: LatLng(z.lat, z.lng),
                    radius: z.radiusM,
                    useRadiusInMeter: true,
                    color: theme.colorScheme.primary.withValues(alpha: 0.25),
                    borderColor: theme.colorScheme.primary,
                    borderStrokeWidth: 2,
                  ),
              ],
            ),
            // Under the zones' remove buttons: a zone at home has both at one
            // spot, and the dot hid the button.
            if (_userLatLng case final me?)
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
                          key: ValueKey('privacy-zones-reader-place'),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            MarkerLayer(
              markers: [
                for (var i = 0; i < _zones.length; i++)
                  Marker(
                    point: LatLng(_zones[i].lat, _zones[i].lng),
                    width: 48,
                    height: 48,
                    // semantics-children: the child draws no text, and keeps its own tap
                    child: Semantics(
                      button: true,
                      label: AppLocalizations.of(
                        context,
                      ).privacyZonesRemoveSemantics,
                      child: GestureDetector(
                        onTap: () => _confirmRemoveZone(i),
                        child: Center(
                          child: Icon(
                            Icons.cancel_outlined,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
        overlays: [
          if (_searchOpen)
            Material(
              elevation: 4,
              child: PlaceSearchPanel(
                results: _searchResults,
                unavailable: _searchUnavailable,
                onSelect: _onSearchResultTap,
                onRetry: () => _runPlaceSearch(_searchCtl.text),
              ),
            ),
        ],
        controls: [
          MapRoundButton(
            key: const ValueKey('privacy-zones-locate'),
            icon: Icons.my_location,
            label: l10n.heatmapLocateMe,
            showsProgress: true,
            onPressed: _locate,
          ),
          MapRoundButton(
            key: const ValueKey('privacy-zones-zoom-in'),
            icon: Icons.add,
            label: l10n.exploreMapZoomIn,
            onPressed: () => _zoomBy(1),
          ),
          MapRoundButton(
            key: const ValueKey('privacy-zones-zoom-out'),
            icon: Icons.remove,
            label: l10n.exploreMapZoomOut,
            onPressed: () => _zoomBy(-1),
          ),
        ],
        attribution: MapAttribution(darkBasemap: darkBasemap),
        // Save opens the panel: with a header the panel gets under a third of
        // the page less the system bar, and as its last row Save rested out
        // of view on a phone on its side or under a wrapped location note.
        // The 4 dp above it is what lets it rest whole at 2x text over a
        // gesture bar there.
        panel: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton(
                key: const ValueKey('privacy-zones-save'),
                onPressed: _saving ? null : _save,
                child: _saving
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          semanticsLabel: l10n.privacyZonesSaving,
                        ),
                      )
                    : Text(l10n.privacyZonesSave),
              ),
              if (status != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      status,
                      key: const Key('privacy-zones-status'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: saveFailure != null
                            ? theme.colorScheme.error
                            : null,
                      ),
                    ),
                  ),
                ),
              if (_locateProblem case final problem?)
                // Its button under the note, not beside it: at a large
                // text size its label alone is wider than a narrow phone.
                Padding(
                  key: const Key('privacy-zones-locate-note'),
                  padding: const EdgeInsets.only(top: 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(problem.message, style: theme.textTheme.bodyMedium),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: LocateProblemButton(
                            problem: problem, onRetry: _locate),
                      ),
                    ],
                  ),
                ),
              if (_zones.isNotEmpty)
                // A Wrap, so at a large text size Clear all drops under the
                // count instead of sitting beside a column of wrapped words.
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      l10n.privacyZonesCount(_zones.length),
                      style: theme.textTheme.bodySmall,
                    ),
                    TextButton.icon(
                      onPressed: _confirmClearAll,
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: Text(l10n.privacyZonesClearAll),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
