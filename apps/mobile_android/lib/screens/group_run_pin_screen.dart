import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart'
    show MapBarTitle, MapFirstPage, MapRoundButton, ReaderPlaceDot;

import '../geocoding.dart';
import '../known_place.dart';
import '../l10n/gen/app_localizations.dart';
import '../map_zoom_step.dart';
import '../quiet_location.dart';
import '../widgets/locate_problem.dart';
import '../widgets/live_run_map.dart'
    show basemapTileLayer, basemapVoidColour, currentBasemapIsDark, currentTileUrl;
import '../widgets/map_attribution.dart';

/// Where a posted group run meets (issue #1623): the runner taps the map to
/// drop the pin and taps again to move it, then Use this pin hands it back
/// to the form. Opens on the pin already dropped, else on the place the form
/// names (geocoded), else on the best place the app knows without asking.
/// A map-first page on the seven layout rules (decisions § 2989): the round
/// control stack only over the map, the one filled button in the panel.
class GroupRunPinScreen extends StatefulWidget {
  const GroupRunPinScreen({
    super.key,
    this.initial,
    this.placeQuery,
    this.geocoder,
    this.knownPlace,
    this.locate = locateForBrowse,
  });

  final LatLng? initial;

  /// The meeting point's name as typed, looked up when no pin is dropped yet.
  final String? placeQuery;

  /// Test seam; production geocodes through [lookupPlace].
  final Future<PlaceLookup> Function(String query)? geocoder;

  /// Test seam; production reads [bestKnownPlace], which never prompts.
  final Future<KnownPlace?> Function()? knownPlace;

  /// Where I am, the one control that may prompt.
  final Future<Position> Function() locate;

  @override
  State<GroupRunPinScreen> createState() => _GroupRunPinScreenState();
}

class _GroupRunPinScreenState extends State<GroupRunPinScreen> {
  final _map = MapController();
  bool _mapReady = false;
  LatLng? _pin;
  LatLng? _me;
  String? _note;
  LocateProblem? _locateProblem;

  /// Set by a gesture, a zoom button or Locate: the start this page looks
  /// up afterwards no longer moves the camera.
  bool _moved = false;

  static const _fallback = LatLng(51.5074, -0.1278);

  @override
  void initState() {
    super.initState();
    _pin = widget.initial;
    if (_pin == null) unawaited(_findStart());
  }

  Future<void> _findStart() async {
    final query = widget.placeQuery?.trim() ?? '';
    LatLng? at;
    if (query.isNotEmpty) {
      PlaceLookup answer;
      try {
        answer = await (widget.geocoder ??
            (q) => lookupPlace(q,
                apiKey: dotenv.env['MAPTILER_KEY'] ?? ''))(query);
      } catch (e) {
        debugPrint('group run pin: place lookup failed: $e');
        answer = const PlaceLookup.unavailable();
      }
      final hit = answer.place;
      if (hit != null) at = LatLng(hit.lat, hit.lng);
      if (mounted) {
        final l10n = AppLocalizations.of(context);
        setState(() {
          if (hit != null) {
            _pin = at;
          } else {
            _note = answer.status == PlaceLookupStatus.unavailable
                ? l10n.groupRunPlaceUnavailable
                : l10n.groupRunPlaceNotFound;
          }
        });
      }
    }
    if (at == null) {
      try {
        final known = await (widget.knownPlace ?? bestKnownPlace)();
        if (known != null) at = LatLng(known.lat, known.lng);
      } catch (e) {
        debugPrint('group run pin: no known place: $e');
      }
    }
    if (at != null && mounted && _mapReady && !_moved) _map.move(at, 15);
  }

  Future<void> _locate() async {
    try {
      final pos = await widget.locate();
      if (!mounted || !_mapReady) return;
      final me = LatLng(pos.latitude, pos.longitude);
      _moved = true;
      setState(() {
        _me = me;
        _note = null;
        _locateProblem = null;
      });
      // Never out: a closer view keeps its zoom, as Explore's locate does.
      _map.move(me, math.max(_map.camera.zoom, 15));
    } catch (e) {
      debugPrint('group run pin: locate failed: $e');
      if (mounted) {
        final l10n = AppLocalizations.of(context);
        setState(() => _locateProblem = LocateProblem.from(l10n, e));
      }
    }
  }

  void _zoomBy(double delta) {
    if (!_mapReady) return;
    _moved = true;
    _map.move(_map.camera.center, mapZoomStep(_map.camera, delta));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final dark = currentBasemapIsDark(context);
    final pin = _pin;
    return MapFirstPage(
      appBar: AppBar(title: MapBarTitle(l10n.groupRunPlaceLabel)),
      map: FlutterMap(
        mapController: _map,
        options: MapOptions(
          backgroundColor: basemapVoidColour(darkBasemap: dark),
          initialCenter: pin ?? _fallback,
          initialZoom: pin == null ? 12 : 15,
          // North-up: the control stack has no compass.
          interactionOptions: const InteractionOptions(
            flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
          ),
          onMapReady: () => _mapReady = true,
          onPositionChanged: (_, hasGesture) {
            if (hasGesture) _moved = true;
          },
          onTap: (_, at) => setState(() => _pin = at),
        ),
        children: [
          basemapTileLayer(urlTemplate: currentTileUrl(context)),
          if (_me case final me?)
            MarkerLayer(markers: [
              Marker(
                point: me,
                width: 24,
                height: 24,
                child: IgnorePointer(
                  child: Semantics(
                    label: l10n.exploreYourPlace,
                    excludeSemantics: true,
                    child: const ReaderPlaceDot(),
                  ),
                ),
              ),
            ]),
          if (pin != null)
            MarkerLayer(markers: [
              Marker(
                point: pin,
                width: 40,
                height: 40,
                alignment: Alignment.topCenter,
                child: Icon(
                  Icons.place,
                  key: const ValueKey('group-run-pin-marker'),
                  size: 40,
                  color: theme.colorScheme.primary,
                  semanticLabel: l10n.groupRunPlaceLabel,
                ),
              ),
            ]),
        ],
      ),
      controls: [
        MapRoundButton(
          key: const ValueKey('group-run-pin-locate'),
          icon: Icons.my_location,
          label: l10n.heatmapLocateMe,
          showsProgress: true,
          onPressed: _locate,
        ),
        MapRoundButton(
          icon: Icons.add,
          label: l10n.exploreMapZoomIn,
          onPressed: () => _zoomBy(1),
        ),
        MapRoundButton(
          icon: Icons.remove,
          label: l10n.exploreMapZoomOut,
          onPressed: () => _zoomBy(-1),
        ),
      ],
      attribution: MapAttribution(darkBasemap: dark),
      panel: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_locateProblem?.message ?? _note ?? l10n.groupRunPinTapHint,
                style: theme.textTheme.bodyMedium),
            if (_locateProblem case final problem?)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: LocateProblemButton(problem: problem, onRetry: _locate),
              ),
            const SizedBox(height: 8),
            FilledButton.icon(
              key: const ValueKey('group-run-pin-use'),
              onPressed: pin == null ? null : () => Navigator.of(context).pop(pin),
              icon: const Icon(Icons.check),
              label: Text(l10n.groupRunUsePin),
            ),
          ],
        ),
      ),
    );
  }
}
