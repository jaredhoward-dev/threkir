import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/corner_radii.dart';
import '../theme/spacing.dart';
import 'counted_icon.dart';
import 'map_first_page.dart';

/// The bottom sheet of a [MapBrowsePage]: everything on the page that is not
/// the map. Collapsed it shows [countLabel] and the page's layer summary;
/// raised, [slivers] (the list in view, or the sheet's empty / error /
/// "closest" note as a sliver). A [card] replaces all of that: the tapped pin
/// or line as one card with its actions, until the host clears it.
@immutable
class MapBrowseSheet {
  const MapBrowseSheet({
    required this.countLabel,
    required this.slivers,
    this.card,
    this.note,
    this.controller,
    this.sideWidth,
    this.sideHeader,
    this.onScroll,
  });

  /// Already localized: "12 in view", "100+ routes".
  final String countLabel;
  final List<Widget> slivers;
  final Widget? card;

  /// Why something the reader just asked for did not happen (a refused
  /// location), above the list and above an open [card].
  final Widget? note;
  final DraggableScrollableController? controller;

  /// [MapFirstSheet.sideWidth].
  final double Function(BoxConstraints map)? sideWidth;

  /// [MapFirstSheet.sideHeader].
  final Widget? sideHeader;
  final bool Function(ScrollNotification notification)? onScroll;

  /// The collapsed size until the peek has been measured
  /// ([MapFirstSheet.peek]).
  static const double peekSize = 0.18;
  static const double listSize = 0.5;
  static const double fullSize = 0.85;
}

/// One browse map (issue #1558, decisions § 2881): a [MapFirstPage] whose top
/// edge carries a floating search bar naming the query and the layers that
/// are on, with a Filters button badged by [filtersCount]; whose end edge
/// stacks one round locate button and zoom; and whose bottom is a
/// [MapBrowseSheet]. The web `MapBrowsePage` is the canonical; the layer
/// logic both read is the `map_browse` parity pair.
///
/// [leading] floats at the bar's start (a hub's view menu). Keys the host
/// passes ([searchKey], [filtersKey], [locateKey]) land on the hit-testable
/// buttons, so a layout test can find them.
class MapBrowsePage extends StatelessWidget {
  const MapBrowsePage({
    super.key,
    required this.map,
    required this.query,
    required this.searchLabel,
    required this.layerSummary,
    required this.onSearch,
    this.clearQueryLabel,
    this.onClearQuery,
    required this.filtersLabel,
    required this.filtersCount,
    required this.onFilters,
    required this.locateLabel,
    required this.onLocate,
    required this.zoomInLabel,
    required this.onZoomIn,
    required this.zoomOutLabel,
    required this.onZoomOut,
    required this.sheet,
    this.leading,
    this.appBar,
    this.overlays = const [],
    this.attribution,
    this.bottomClearance = 0,
    this.bottomClearanceSpan,
    this.searchKey,
    this.filtersKey,
    this.locateKey,
  });

  final Widget map;

  /// The search text, or empty when there is none; the bar shows
  /// [searchLabel] then.
  final String query;

  /// Already localized; also the search bar's accessible name.
  final String searchLabel;

  /// One line naming the layers that are on, from `layerSummary`.
  final String layerSummary;
  final VoidCallback onSearch;

  /// With both, a bar holding a [query] ends in a clear button.
  final String? clearQueryLabel;
  final VoidCallback? onClearQuery;
  final String filtersLabel;
  final int filtersCount;
  final VoidCallback onFilters;
  final String locateLabel;
  final FutureOr<void> Function() onLocate;
  final String zoomInLabel;
  final VoidCallback onZoomIn;
  final String zoomOutLabel;
  final VoidCallback onZoomOut;
  final MapBrowseSheet sheet;
  final Widget? leading;
  final PreferredSizeWidget? appBar;

  /// Laid over the map under the search bar.
  final List<Widget> overlays;

  final Widget? attribution;
  final double bottomClearance;

  /// [MapFirstPage.bottomClearanceSpan].
  final ({double left, double right})? bottomClearanceSpan;
  final Key? searchKey;
  final Key? filtersKey;
  final Key? locateKey;

  /// The least the search bar keeps when [leading] is wide: its icon, the
  /// clear button a kept query brings, and a few characters of each line.
  static const double minSearchWidth = 160;
  static const double _roundButtonSize = 48;

  @override
  Widget build(BuildContext context) {
    final card = sheet.card;
    return MapFirstPage(
      map: map,
      appBar: appBar,
      topBar: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppInsets.gutter, AppSpace.sm, AppInsets.gutter, 0),
        child: LayoutBuilder(builder: (context, constraints) {
          // The leading widget takes its own width as long as the search
          // bar keeps [minSearchWidth], so a long view-menu label at a
          // large text size shrinks before the bar loses its two lines.
          final leadMax = (constraints.maxWidth -
                  _roundButtonSize -
                  AppSpace.sm -
                  AppSpace.xs -
                  minSearchWidth)
              .clamp(0.0, double.infinity);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (leading case final lead?) ...[
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: leadMax),
                  child: lead,
                ),
                const SizedBox(width: AppSpace.xs),
              ],
              Expanded(
                child: _SearchBar(
                  key: searchKey,
                  query: query,
                  label: searchLabel,
                  summary: layerSummary,
                  onPressed: onSearch,
                  clearLabel: clearQueryLabel,
                  onClear: onClearQuery,
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              MapRoundButton(
                key: filtersKey,
                icon: Icons.tune,
                label: filtersLabel,
                count: filtersCount,
                onPressed: onFilters,
              ),
            ],
          );
        }),
      ),
      overlays: [
        for (final overlay in overlays)
          Padding(
              padding: const EdgeInsets.only(top: 64), child: overlay),
      ],
      controls: [
        MapRoundButton(
          key: locateKey,
          icon: Icons.my_location,
          label: locateLabel,
          showsProgress: true,
          onPressed: onLocate,
        ),
        MapRoundButton(
            icon: Icons.add, label: zoomInLabel, onPressed: onZoomIn),
        MapRoundButton(
            icon: Icons.remove, label: zoomOutLabel, onPressed: onZoomOut),
      ],
      attribution: attribution,
      bottomClearance: bottomClearance,
      bottomClearanceSpan: bottomClearanceSpan,
      sheet: MapFirstSheet(
        controller: sheet.controller,
        sideWidth: sheet.sideWidth,
        sideHeader: sheet.sideHeader,
        onScroll: sheet.onScroll,
        initialSize: MapBrowseSheet.peekSize,
        minSize: MapBrowseSheet.peekSize,
        maxSize: MapBrowseSheet.fullSize,
        snapSizes: const [MapBrowseSheet.listSize],
        peek: card != null
            ? null
            : _Peek(count: sheet.countLabel),
        slivers: [
          if (sheet.note case final note?) SliverToBoxAdapter(child: note),
          if (card != null)
            SliverToBoxAdapter(
              child: Padding(
                key: const ValueKey('map-browse-card'),
                padding: const EdgeInsets.fromLTRB(
                    AppInsets.gutter, 0, AppInsets.gutter, AppSpace.md),
                child: card,
              ),
            )
          else
            ...sheet.slivers,
        ],
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  const _SearchBar({
    super.key,
    required this.query,
    required this.label,
    required this.summary,
    required this.onPressed,
    this.clearLabel,
    this.onClear,
  });

  final String query;
  final String label;
  final String summary;
  final VoidCallback onPressed;
  final String? clearLabel;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted =
        theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final hasQuery = query.trim().isNotEmpty;
    final clear = onClear;
    final clearName = clearLabel;
    final clears = hasQuery && clear != null && clearName != null;
    return Material(
      color: scheme.surface,
      elevation: 2,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              button: true,
              excludeSemantics: true,
              label: '${hasQuery ? query : label}, $summary',
              onTap: onPressed,
              child: InkWell(
                onTap: onPressed,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: EdgeInsetsDirectional.fromSTEB(AppSpace.smPlus,
                        AppSpace.xs, clears ? 0 : AppSpace.md, AppSpace.xs),
                    child: Row(
                      children: [
                        Icon(Icons.search, color: scheme.onSurfaceVariant),
                        const SizedBox(width: AppSpace.sm),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                hasQuery ? query : label,
                                key: const ValueKey('map-browse-query'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  color: hasQuery
                                      ? scheme.onSurface
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                              Text(
                                summary,
                                key: const ValueKey('map-browse-summary'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: muted,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (clears)
            IconButton(
              key: const ValueKey('map-browse-clear'),
              tooltip: clearName,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: clear,
              icon: const Icon(Icons.close),
            ),
        ],
      ),
    );
  }
}

/// The collapsed sheet: how many items are in view. The layers that are on are
/// named in the search bar, so they are not said again here.
class _Peek extends StatelessWidget {
  const _Peek({required this.count});

  final String count;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(
            AppInsets.gutter, 0, AppInsets.gutter, AppSpace.sm),
        child: Text(
          count,
          key: const ValueKey('map-browse-count'),
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.w600),
        ),
      );
}

/// A round 48 dp button over a map, named by [label] for a screen reader and
/// a long press. [count] badges it.
///
/// Given [selected], it is a toggle in the same stack (the recording map's
/// heading-up): a screen reader hears it as toggled on or off, and on it
/// wears the primary container with [selectedIcon].
class MapRoundButton extends StatefulWidget {
  const MapRoundButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.count = 0,
    this.selected,
    this.selectedIcon,
    this.enabled = true,
    this.showsProgress = false,
  });

  final IconData icon;

  /// Already localized.
  final String label;

  final FutureOr<void> Function() onPressed;

  /// While the future [onPressed] returns runs, shows a spinner and takes no
  /// second tap: for Locate, which can wait seconds on a fix and looked dead.
  /// Off by default, since a button that opens a sheet also returns a future.
  final bool showsProgress;
  final int count;

  /// Null for a plain button; true or false for a toggle.
  final bool? selected;
  final IconData? selectedIcon;
  final bool enabled;

  @override
  State<MapRoundButton> createState() => _MapRoundButtonState();
}

class _MapRoundButtonState extends State<MapRoundButton> {
  bool _busy = false;

  Future<void> _press() async {
    final running = widget.onPressed();
    if (!widget.showsProgress || running is! Future<void>) return;
    setState(() => _busy = true);
    try {
      await running;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final MapRoundButton(:icon, :label, :count, :selected, :selectedIcon) =
        widget;
    final on = selected ?? false;
    final button = IconButton(
      tooltip: label,
      onPressed: _busy || !widget.enabled ? null : _press,
      style: IconButton.styleFrom(
        backgroundColor: on ? scheme.primaryContainer : scheme.surface,
        foregroundColor: on ? scheme.onPrimaryContainer : scheme.onSurface,
        disabledBackgroundColor: scheme.surface,
        disabledForegroundColor: scheme.onSurfaceVariant,
        elevation: 2,
        shadowColor: scheme.shadow,
        minimumSize: const Size.square(48),
      ),
      icon: _busy
          ? const SizedBox.square(
              key: ValueKey('map-round-button-busy'),
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : CountedIcon(
              icon: on ? (selectedIcon ?? icon) : icon,
              count: count,
            ),
    );
    if (selected == null) return button;
    // Merged, so a screen reader hears one button that is named and toggled,
    // not a bare toggled node around a separate button.
    return MergeSemantics(child: Semantics(toggled: on, child: button));
  }
}

/// One layer row of [MapLayersSection].
@immutable
class MapLayerSwitch {
  const MapLayerSwitch({
    required this.id,
    required this.label,
    required this.on,
    this.note,
    this.colour,
  });

  /// The layer's wire name; also its test key, `map-layer-<id>`.
  final String id;

  /// Already localized.
  final String label;
  final bool on;

  /// One line under the label saying what the layer shows. Already localized.
  final String? note;

  /// The colour the layer's pins wear, as a dot before the label, so the
  /// sheet is the map's key. The label names the layer; the dot never
  /// stands alone.
  final Color? colour;
}

/// The layer switches at the top of a browse map's Filters sheet: one
/// `SwitchListTile` per layer, in the canonical order the host passes.
class MapLayersSection extends StatelessWidget {
  const MapLayersSection({
    super.key,
    required this.title,
    required this.layers,
    required this.onChanged,
  });

  /// Already localized.
  final String title;
  final List<MapLayerSwitch> layers;
  final void Function(String id, bool on) onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.xs),
          child: Text(title, style: theme.textTheme.titleSmall),
        ),
        for (final layer in layers)
          SwitchListTile(
            key: ValueKey('map-layer-${layer.id}'),
            contentPadding: EdgeInsets.zero,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.sm)),
            secondary: layer.colour == null
                ? null
                : ExcludeSemantics(
                    child: Container(
                      key: ValueKey('map-layer-colour-${layer.id}'),
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                          color: layer.colour, shape: BoxShape.circle),
                    ),
                  ),
            title: Text(layer.label),
            subtitle: layer.note == null ? null : Text(layer.note!),
            value: layer.on,
            onChanged: (v) => onChanged(layer.id, v),
          ),
      ],
    );
  }
}

/// The reader's own place on a browse map: a blue dot in a white halo, the
/// twin of MapLibre's `GeolocateControl` marker. The host lays it in its map's
/// marker layer above the layer pins once a fix is known, and draws the fix's
/// accuracy as a ring in metres round it with the map's own circle layer, so
/// the ring scales with the zoom and the dot does not.
class ReaderPlaceDot extends StatelessWidget {
  const ReaderPlaceDot({super.key, this.size = 24});

  /// The halo's diameter; the dot inside is a fixed 14.
  final double size;

  static const Color dotColour = Color(0xFF1A73E8);

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: 0.6),
          ),
          child: Center(
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: dotColour,
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 4,
                    offset: Offset(0, 1),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
