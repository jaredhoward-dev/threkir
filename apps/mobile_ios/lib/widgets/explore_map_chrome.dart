import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppRadius,
        AppSearchField,
        AppSpace,
        EmptyState,
        ListCard,
        LoadingState,
        SectionHeader,
        SheetScaffold;

import '../geocoding.dart' show PlaceResult, PlaceSearchOutcome;
import '../l10n/gen/app_localizations.dart';
import '../routes_views.dart';
import 'error_state.dart';
import 'place_search_panel.dart';
import 'unverified_tag.dart';


/// The pieces Explore routes, Explore segments and Mine share (decisions
/// § 2611): one menu for the three views, the card a tapped route opens,
/// "Which route?", the search sheet and the roomier list card.

String routesShowLabel(AppLocalizations l10n, RoutesShow show) =>
    switch (show) {
      RoutesShow.mine => l10n.exploreMapViewMine,
      RoutesShow.routes => l10n.exploreMapViewRoutes,
      RoutesShow.segments => l10n.exploreMapViewSegments,
    };

/// One button naming the view on screen; it opens My routes, Explore routes
/// and Explore segments. It replaced the `Mine · Explore` switch and the
/// `Routes · Segments` chips, two rows the map paid for.
class RoutesViewMenu extends StatelessWidget {
  const RoutesViewMenu({
    super.key,
    required this.show,
    required this.onSelected,
    this.floating = false,
  });

  final RoutesShow show;
  final ValueChanged<RoutesShow> onSelected;

  /// Raised over a map, at the start of its search bar. The row is the
  /// search's, so the menu shows the view's icon alone and its name is the
  /// tooltip, which leaves a kept query room to be read on a narrow phone.
  final bool floating;

  static IconData _icon(RoutesShow v) => switch (v) {
    RoutesShow.mine => Icons.bookmarks_outlined,
    RoutesShow.routes => Icons.route,
    RoutesShow.segments => Icons.timeline,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final label = routesShowLabel(l10n, show);
    return PopupMenuButton<RoutesShow>(
      key: const ValueKey('routes-view-menu'),
      tooltip: l10n.exploreMapViewMenuLabel(label),
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final v in RoutesShow.values)
          PopupMenuItem<RoutesShow>(
            key: ValueKey('routes-view-menu-${v.name}'),
            value: v,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(_icon(v)),
              title: Text(routesShowLabel(l10n, v)),
              trailing: v == show ? const Icon(Icons.check) : null,
            ),
          ),
      ],
      child: Material(
        color: theme.colorScheme.surface,
        elevation: floating ? 2 : 0,
        shape: StadiumBorder(
          side: floating
              ? BorderSide.none
              : BorderSide(color: theme.colorScheme.outlineVariant),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
              floating ? AppSpace.smPlus : AppSpace.md,
              AppSpace.xs,
              floating ? AppSpace.xs : AppSpace.sm,
              AppSpace.xs,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (floating)
                  Icon(_icon(show))
                else
                  Flexible(
                    child: Text(
                      label,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                const SizedBox(width: AppSpace.xs),
                const Icon(Icons.expand_more),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The card a tapped route or segment opens over the map's foot: the whole
/// name, wrapping, an "Official course" line under it rather than a badge on
/// the title line, a "Done" line for a park the reader has ticked, one stats
/// line, then the actions. Close returns to the plain map.
class ExploreSelectedCard extends StatelessWidget {
  const ExploreSelectedCard({
    super.key,
    required this.name,
    required this.stats,
    required this.actions,
    required this.onClose,
    this.onOpen,
    this.official = false,
    this.unverified = false,
    this.done = false,
    this.detail,
  });

  final String name;
  final bool official;

  /// A runner's posted group run (decisions § 2982): the Unverified tag on a
  /// line of its own under the name, as web's Explore card shows it.
  final bool unverified;
  final bool done;
  final String? detail;
  final String stats;
  final List<Widget> actions;
  final VoidCallback onClose;

  /// Opens the item's own page from its name, as the park page's picked course
  /// does, so a card needs no Details button (issue #1631 rule 4).
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final open = onOpen;
    final title = Text(
      name,
      key: const ValueKey('explore-card-name'),
      style: theme.textTheme.titleLarge,
    );
    // Flat on the sheet, its text on the list's own edge, as the park page
    // draws a picked course: a raised card indented it 16 dp more.
    return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Semantics(
                      header: true,
                      link: open != null,
                      child: open == null
                          ? title
                          : InkWell(
                              key: const ValueKey('explore-card-open'),
                              onTap: open,
                              borderRadius: BorderRadius.circular(AppRadius.xs),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Flexible(child: title),
                                  ExcludeSemantics(
                                    child: Icon(
                                      Icons.chevron_right,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                    ),
                  ),
                ),
                IconButton(
                  key: const ValueKey('explore-card-close'),
                  tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: onClose,
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(end: AppSpace.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (official)
                    ExploreOfficialLine(label: l10n.exploreMapOfficialCourse),
                  if (unverified)
                    const Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: UnverifiedTag(
                          key: ValueKey('explore-card-unverified')),
                    ),
                  if (done)
                    ExploreOfficialLine(
                      key: const ValueKey('explore-card-done'),
                      label: l10n.collectionsUnitDone,
                      icon: Icons.check_circle,
                    ),
                  if (detail case final d? when d.trim().isNotEmpty)
                    Text(d, style: muted),
                  Text(stats, style: muted),
                  const SizedBox(height: AppSpace.smPlus),
                  Wrap(
                    spacing: AppSpace.sm,
                    runSpacing: AppSpace.sm,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: actions,
                  ),
                ],
              ),
            ),
          ],
    );
  }
}

/// "Official course", with its mark, on a line of its own under a name; with
/// [icon], another mark worded the same way ("Done" on a ticked park).
class ExploreOfficialLine extends StatelessWidget {
  const ExploreOfficialLine({
    super.key,
    required this.label,
    this.icon = Icons.verified,
  });

  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Text.rich(
        TextSpan(
          children: [
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: const EdgeInsetsDirectional.only(end: 4),
                child: Icon(icon, size: 16, color: color),
              ),
            ),
            TextSpan(text: label),
          ],
        ),
        style: theme.textTheme.bodyMedium?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// One row of a list of routes or segments: a 76 dp shape on the left, the
/// whole name, the Official line and the stats on the right. Mine passes its
/// own [trailing] actions and selection.
///
/// The shape gives back the room the name's text grows into: it is
/// [thumbnailSize] divided by the text scale, and below [minThumbnailSize] it
/// is left out. At that size [trailing] moves under the texts too, so the
/// name has the card's whole width and the controls sit on its bottom edge.
/// At 2x on a 320 dp phone a fixed 76 dp shape and a trailing column left
/// the name about 50 dp, so it broke letter by letter into a card several
/// times the height of the list, its star hidden under the header.
class ExploreListCard extends StatelessWidget {
  const ExploreListCard({
    super.key,
    required this.name,
    required this.stats,
    required this.thumbnail,
    required this.onTap,
    this.official = false,
    this.detail,
    this.badge,
    this.trailing,
    this.onLongPress,
    this.selecting = false,
    this.selected = false,
  });

  static const double thumbnailSize = 76;

  static const double minThumbnailSize = 40;

  /// The shape's side at [textScale], or null when it is left out.
  static double? thumbnailSideFor(double textScale) {
    final side = textScale <= 1 ? thumbnailSize : thumbnailSize / textScale;
    return side < minThumbnailSize ? null : side;
  }

  final String name;
  final bool official;
  final String? detail;
  final String stats;
  final Widget thumbnail;
  final VoidCallback onTap;
  final Widget? badge;
  final Widget? trailing;
  final VoidCallback? onLongPress;
  final bool selecting;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final side =
        thumbnailSideFor(MediaQuery.textScalerOf(context).scale(14) / 14);
    return ListCard.row(
      margin: EdgeInsets.zero,
      dense: true,
      onTap: onTap,
      onLongPress: onLongPress,
      selecting: selecting,
      selected: selected,
      leadingWidth: side,
      leading: side == null
          ? null
          : SizedBox.square(
              dimension: side,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: ColoredBox(
                  color: theme.colorScheme.surfaceContainerHighest,
                  child: thumbnail,
                ),
              ),
            ),
      title: name,
      titleMaxLines: 99,
      badge: badge,
      meta: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (official)
            ExploreOfficialLine(label: l10n.exploreMapOfficialCourse),
          if (detail case final d? when d.trim().isNotEmpty)
            Text(d, style: muted),
          Text(stats, style: muted),
        ],
      ),
      trailing: side == null ? null : trailing,
      actions: [if (side == null && trailing != null) trailing!],
    );
  }
}

/// "Which route?": a tap that landed on several overlapping routes lists
/// them by name instead of opening whichever was drawn on top. Resolves to
/// the chosen id.
Future<String?> showExplorePicker(
  BuildContext context, {
  required String title,
  required List<({String id, String name, String stats})> items,
}) {
  return showModalBottomSheet<String>(
    context: context,
    builder: (sheetContext) => SheetScaffold(
      title: Text(title),
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final item in items)
            ListTile(
              key: ValueKey('explore-picker-${item.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text(item.name),
              subtitle: Text(item.stats),
              onTap: () => Navigator.of(sheetContext).pop(item.id),
            ),
        ],
      ),
    ),
  );
}

/// One match in [showExploreSearch]'s list.
typedef ExploreSearchHit = ({String id, String name, String meta});

/// A tall sheet with a search field and its matches, for finding a route or
/// segment anywhere rather than only in view. [search] runs a short pause
/// after the last keystroke. Resolves to the chosen id. With [onQuery] the
/// sheet opens on [initialQuery] and hands each searched text back, so the
/// host's map narrows behind it, and the keyboard's search key closes the
/// sheet on that text. With [places] the same text is also looked up as a
/// place, listed under its own heading after the named hits as web lists
/// them; picking one closes the sheet and hands it to [onPlace].
Future<String?> showExploreSearch(
  BuildContext context, {
  required String hint,
  String initialQuery = '',
  ValueChanged<String>? onQuery,
  required Future<List<ExploreSearchHit>> Function(String query) search,
  Future<PlaceSearchOutcome> Function(String query)? places,
  ValueChanged<PlaceResult>? onPlace,
  required String emptyText,
  required String failedText,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ExploreSearchSheet(
      hint: hint,
      initialQuery: initialQuery,
      onQuery: onQuery,
      search: search,
      places: places,
      onPlace: onPlace,
      emptyText: emptyText,
      failedText: failedText,
    ),
  );
}

class _ExploreSearchSheet extends StatefulWidget {
  const _ExploreSearchSheet({
    required this.hint,
    required this.initialQuery,
    required this.onQuery,
    required this.search,
    required this.places,
    required this.onPlace,
    required this.emptyText,
    required this.failedText,
  });

  final String hint;
  final String initialQuery;
  final ValueChanged<String>? onQuery;
  final Future<List<ExploreSearchHit>> Function(String query) search;
  final Future<PlaceSearchOutcome> Function(String query)? places;
  final ValueChanged<PlaceResult>? onPlace;
  final String emptyText;
  final String failedText;

  @override
  State<_ExploreSearchSheet> createState() => _ExploreSearchSheetState();
}

class _ExploreSearchSheetState extends State<_ExploreSearchSheet> {
  late final _controller = TextEditingController(text: widget.initialQuery);
  Timer? _typing;
  List<ExploreSearchHit> _hits = const [];
  List<PlaceResult> _places = const [];
  bool _placesUnavailable = false;
  bool _busy = false;
  bool _failed = false;
  String _query = '';
  int _reads = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _run(widget.initialQuery, places: false);
      });
    }
  }

  void _submit(String text) {
    final onQuery = widget.onQuery;
    if (onQuery == null) {
      _run(text);
      return;
    }
    _typing?.cancel();
    onQuery(text.trim());
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _typing?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _typing?.cancel();
    _typing = Timer(const Duration(milliseconds: 400), () => _run(text));
  }

  /// [places] is false for the kept search the sheet opens on, so nothing
  /// goes to the geocoder until the reader types.
  Future<void> _run(String text, {bool places = true}) async {
    final q = text.trim();
    final read = ++_reads;
    widget.onQuery?.call(q);
    if (q.isEmpty) {
      setState(() {
        _query = '';
        _hits = const [];
        _places = const [];
        _placesUnavailable = false;
        _failed = false;
        _busy = false;
      });
      return;
    }
    setState(() {
      _query = q;
      _busy = true;
    });
    if (places) unawaited(_findPlaces(q, read));
    try {
      final hits = await widget.search(q);
      if (!mounted || read != _reads) return;
      setState(() {
        _hits = hits;
        _failed = false;
        _busy = false;
      });
    } catch (e) {
      debugPrint('explore search failed: $e');
      if (!mounted || read != _reads) return;
      setState(() {
        _failed = true;
        _busy = false;
      });
    }
  }

  /// The place lookup stands apart from the named one: when it fails, the
  /// named hits stay.
  Future<void> _findPlaces(String q, int read) async {
    final places = widget.places;
    if (places == null) return;
    var found = const <PlaceResult>[];
    var unavailable = false;
    try {
      final outcome = await places(q);
      found = outcome.results;
      unavailable = outcome.isUnavailable;
    } catch (e) {
      debugPrint('explore place search failed: $e');
      unavailable = true;
    }
    if (!mounted || read != _reads) return;
    setState(() {
      _places = found;
      _placesUnavailable = unavailable;
    });
  }

  void _pickPlace(PlaceResult place) {
    _typing?.cancel();
    Navigator.of(context).pop();
    widget.onPlace?.call(place);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SheetScaffold.expanding(
      pinned: AppSearchField(
        key: const ValueKey('explore-search-field'),
        controller: _controller,
        hint: widget.hint,
        clearTooltip: l10n.commonClearSearch,
        autofocus: true,
        onChanged: _onChanged,
        onSubmitted: _submit,
      ),
      // The one-row state forms, though the hits are the sheet's main list:
      // the field autofocuses, so the keyboard covers most of the sheet and a
      // full-size state would sit under it (decisions § 2686).
      slivers: [
        // A first search draws skeleton rows where the hits will stand; a
        // refined one keeps the last hits and shows a spinner over them.
        if (_busy && _hits.isEmpty)
          SliverToBoxAdapter(
            child: LoadingState.section(
              label: l10n.commonLoading,
              hasLeading: false,
              padding: const EdgeInsets.all(AppSpace.md),
            ),
          )
        else if (_busy)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(AppSpace.md),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          ),
        if (!_busy && _failed)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
              child: AppErrorState.inline(
                key: const ValueKey('explore-search-failed'),
                message: widget.failedText,
                onRetry: () => _run(_query),
              ),
            ),
          )
        else if (!_busy && _query.isNotEmpty && _hits.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
              child: EmptyState.inline(
                key: const ValueKey('explore-search-empty'),
                icon: Icons.search_off,
                title: widget.emptyText,
              ),
            ),
          ),
        SliverList.builder(
          itemCount: _hits.length,
          itemBuilder: (context, i) {
            final hit = _hits[i];
            return ListTile(
              key: ValueKey('explore-search-hit-${hit.id}'),
              title: Text(hit.name),
              subtitle: hit.meta.isEmpty ? null : Text(hit.meta),
              onTap: () => Navigator.of(context).pop(hit.id),
            );
          },
        ),
        if (_places.isNotEmpty || _placesUnavailable) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppSpace.md, AppSpace.md, AppSpace.md, AppSpace.xs),
              child: SectionHeader(
                key: const ValueKey('explore-search-places'),
                label: l10n.exploreSearchPlacesHeading,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: PlaceSearchPanel(
              results: _places,
              unavailable: _placesUnavailable,
              onSelect: _pickPlace,
              onRetry: () => _findPlaces(_query, _reads),
            ),
          ),
        ],
      ],
    );
  }
}
