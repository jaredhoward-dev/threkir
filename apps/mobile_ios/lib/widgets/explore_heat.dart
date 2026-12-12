import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart' show AppSpace;

import '../explore_viewport.dart' show ViewBounds;
import '../l10n/gen/app_localizations.dart';
import '../map_browse.dart' show HeatSource;
import '../personal_heat.dart';
import '../run_heatmap.dart' show kMaxCellWeight;
import 'live_run_map.dart' show mapHeatOpacity, mapHeatRamp, mapTrackLine;
import 'sheet_note.dart';

/// What Explore's Heat layer has read (issue #1558): everyone's heat points
/// and the club pins per view, the runner's own tracks (the device's and,
/// signed in, the synced ones) once per visit. Every
/// read fails on its own and keeps what it last drew, so Heat never takes
/// another layer down with it.
class ExploreHeat extends ChangeNotifier {
  List<cm.HeatmapPoint> points = const [];
  List<cm.ClubPin> clubs = const [];

  PersonalHeat? mine;
  bool mineLoading = false;
  bool mineFailed = false;
  int mineDone = 0;
  int mineTotal = 0;

  int _generation = 0;
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> read(
    ApiClient api,
    ViewBounds? bounds, {
    required HeatSource source,
    required bool clubs,
    List<cm.Run> localRuns = const [],
  }) async {
    final generation = ++_generation;
    await Future.wait([
      if (source == HeatSource.mine)
        if (mine == null && !mineLoading && !mineFailed)
          loadMine(api, localRuns: localRuns),
      if (source == HeatSource.popular && bounds != null)
        () async {
          try {
            final rows = await api.fetchHeatmapPoints(
              minLng: bounds.west,
              minLat: bounds.south,
              maxLng: bounds.east,
              maxLat: bounds.north,
            );
            if (generation != _generation) return;
            points = rows;
            _changed();
          } catch (e) {
            debugPrint('explore heat read failed: ${safeErrorLabel(e)}');
          }
        }(),
      if (clubs && bounds != null)
        () async {
          try {
            final rows = await api.fetchClubsInBbox(
              minLng: bounds.west,
              minLat: bounds.south,
              maxLng: bounds.east,
              maxLat: bounds.north,
            );
            if (generation != _generation) return;
            this.clubs = rows;
            _changed();
          } catch (e) {
            debugPrint('explore club pins read failed: ${safeErrorLabel(e)}');
          }
        }(),
    ]);
  }

  Future<void> loadMine(ApiClient api,
      {List<cm.Run> localRuns = const []}) async {
    mineLoading = true;
    mineFailed = false;
    mineDone = 0;
    mineTotal = 0;
    _changed();
    try {
      final heat = await loadPersonalHeat(api, localRuns: localRuns,
          onProgress: (done, total) {
        mineDone = done;
        mineTotal = total;
        _changed();
      });
      mine = heat;
    } catch (e) {
      debugPrint('explore personal heat failed: ${safeErrorLabel(e)}');
      mineFailed = true;
    } finally {
      mineLoading = false;
      _changed();
    }
  }
}

/// The heat cloud is whole up to [_fadeMin] and gone by [_fadeMax], while the
/// runner's track lines fade in over the same band: past street level the
/// paths read better than a thinning blob.
const double _fadeMin = 13;
const double _fadeMax = 15.5;

/// The Heat layer's map children, drawn under the pins.
List<Widget> exploreHeatLayers(
  ExploreHeat heat, {
  required HeatSource source,
  required bool clubs,
  required bool darkBasemap,
}) {
  final ramp = mapHeatRamp(darkBasemap: darkBasemap);
  final mine = heat.mine;
  return [
    if (source == HeatSource.popular && heat.points.isNotEmpty)
      CircleLayer(
        key: const ValueKey('explore-heat-popular'),
        circles: [
          for (final p in heat.points)
            CircleMarker(
              point: LatLng(p.lat, p.lng),
              radius: 4,
              color: ramp.last.withValues(alpha: 0.18),
              borderStrokeWidth: 0,
            ),
        ],
      ),
    if (source == HeatSource.mine && mine != null && mine.cells.isNotEmpty)
      Builder(
        key: const ValueKey('explore-heat-mine'),
        builder: (context) {
          final zoom = MapCamera.of(context).zoom;
          final t = ((zoom - _fadeMin) / (_fadeMax - _fadeMin)).clamp(0.0, 1.0);
          final cloud = mapHeatOpacity * (1 - t);
          final lines = mapHeatOpacity * t;
          return Stack(children: [
            if (cloud > 0)
              CircleLayer(circles: [
                for (final c in mine.cells)
                  CircleMarker(
                    point: LatLng(c.lat, c.lng),
                    radius: 6,
                    color: ramp[((c.weight / kMaxCellWeight).clamp(0.0, 1.0) *
                                ramp.length)
                            .floor()
                            .clamp(0, ramp.length - 1)]
                        .withValues(alpha: cloud),
                    borderStrokeWidth: 0,
                  ),
              ]),
            if (lines > 0)
              PolylineLayer(
                key: const ValueKey('explore-heat-mine-lines'),
                polylines: [
                  for (final line in mine.lines)
                    Polyline(
                      points: line,
                      strokeWidth: 2.5,
                      color: mapTrackLine(darkBasemap: darkBasemap)
                          .withValues(alpha: lines),
                    ),
                ],
              ),
          ]);
        },
      ),
    if (clubs && heat.clubs.isNotEmpty)
      MarkerLayer(
        key: const ValueKey('explore-heat-clubs'),
        markers: [
          for (final club in heat.clubs)
            Marker(
              point: LatLng(club.lat, club.lng),
              width: 18,
              height: 18,
              child: Semantics(
                label: club.name,
                excludeSemantics: true,
                child: _ClubPinDot(
                  key: ValueKey('explore-club-${club.id}'),
                  verified: club.isVerified,
                ),
              ),
            ),
        ],
      ),
  ];
}

/// A club pin in the Heat colour, ringed in the primary when the club is
/// verified (verified clubs also rank first in `clubs_in_bbox`).
class _ClubPinDot extends StatelessWidget {
  const _ClubPinDot({super.key, required this.verified});

  final bool verified;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: scheme.secondary,
        border: Border.fromBorderSide(
          BorderSide(
            color: verified ? scheme.primary : scheme.surface,
            width: verified ? 3 : 2,
          ),
        ),
      ),
    );
  }
}

/// The Filters sheet's Heat group, shown while the Heat layer is on: whose
/// heat it draws (offered only to a reader with runs of their own to draw)
/// and the club pins switch.
class ExploreHeatFilters extends StatelessWidget {
  const ExploreHeatFilters({
    super.key,
    required this.source,
    required this.clubs,
    required this.mineOffered,
    required this.onSource,
    required this.onClubs,
  });

  final HeatSource source;
  final bool clubs;
  final bool mineOffered;
  final ValueChanged<HeatSource> onSource;
  final ValueChanged<bool> onClubs;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (mineOffered) ...[
            Text(l10n.exploreHeatSource, style: theme.textTheme.titleSmall),
            const SizedBox(height: AppSpace.sm),
            // semantics-children: a group name, read once before the controls inside it
            Semantics(
              container: true,
              label: l10n.exploreHeatSource,
              child: Wrap(
                spacing: AppSpace.sm,
                runSpacing: AppSpace.xs,
                children: [
                  ChoiceChip(
                    key: const ValueKey('explore-heat-source-popular'),
                    label: Text(l10n.exploreHeatPopular),
                    selected: source == HeatSource.popular,
                    onSelected: (_) => onSource(HeatSource.popular),
                  ),
                  ChoiceChip(
                    key: const ValueKey('explore-heat-source-mine'),
                    label: Text(l10n.runHeatmapTitle),
                    selected: source == HeatSource.mine,
                    onSelected: (_) => onSource(HeatSource.mine),
                  ),
                ],
              ),
            ),
          ],
          SwitchListTile(
            key: const ValueKey('explore-heat-clubs-switch'),
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.clubsTitle),
            subtitle: Text(l10n.exploreHeatClubsNote),
            value: clubs,
            onChanged: onClubs,
          ),
        ],
      ),
    );
  }
}

/// The sheet's line about "Where you've run": how far the download has got,
/// that it failed (with Retry), that there is nothing to draw, or how many
/// runs are drawn.
class ExploreHeatNote extends StatelessWidget {
  const ExploreHeatNote({super.key, required this.heat, required this.onRetry});

  final ExploreHeat heat;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final mine = heat.mine;
    if (heat.mineFailed) {
      return SheetNote(
        key: const ValueKey('explore-heat-mine-failed'),
        icon: Icons.cloud_off,
        title: l10n.runHeatmapErrorTitle,
        action: TextButton(
          key: const ValueKey('explore-heat-mine-retry'),
          onPressed: onRetry,
          child: Text(l10n.errorStateRetry),
        ),
      );
    }
    if (mine == null) {
      return SheetNote(
        key: const ValueKey('explore-heat-mine-loading'),
        icon: Icons.local_fire_department,
        title: heat.mineTotal > 0
            ? l10n.runHeatmapLoadingProgress(heat.mineDone, heat.mineTotal)
            : l10n.runHeatmapLoading,
      );
    }
    if (mine.cells.isEmpty) {
      return SheetNote(
        key: const ValueKey('explore-heat-mine-empty'),
        icon: Icons.local_fire_department,
        title: l10n.runHeatmapEmptyTitle,
        body: l10n.runHeatmapEmptyBody,
      );
    }
    return SheetNote(
      key: const ValueKey('explore-heat-mine-summary'),
      icon: Icons.local_fire_department,
      title: l10n.runHeatmapLegendSummary(mine.runs),
    );
  }
}
