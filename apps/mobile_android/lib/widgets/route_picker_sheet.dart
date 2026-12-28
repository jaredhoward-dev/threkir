import 'dart:async';

import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart' as cm;
import 'package:core_models/core_models.dart' show DistanceUnit;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppSearchField,
        AppSemanticColors,
        ProgressBar,
        SectionHeader,
        SheetScaffold;

import '../backend_timeout.dart';
import '../l10n/gen/app_localizations.dart';
import '../local_route_store.dart';
import '../offline_tile_pack.dart' show OfflineTilePackStore;
import '../preferences.dart';
import '../server_route_reconcile.dart' show reconcileServerRoutes;
import 'offline_pack_status.dart';

/// The runner's answer from [pickRoute]. "No route" is an answer of its own,
/// so a caller can clear its selection on it and leave the selection alone on
/// a cancel, which [pickRoute] reports as `null`.
sealed class RoutePick {
  const RoutePick();
}

final class RoutePicked extends RoutePick {
  final cm.Route route;
  const RoutePicked(this.route);
}

final class NoRoutePicked extends RoutePick {
  const NoRoutePicked();
}

/// Opens the route picker sheet, the one picker every "choose a route" opens
/// (the Run tab's options, the runner menu's All routes, a past run's route).
/// [selected] is marked the way the Guided run sheet marks its choice.
/// [offerNoRoute] is false where clearing has nothing to clear: the runner
/// menu opens it only to start a run on a route.
///
/// Given [store] and a signed-in [api], the sheet opens on what the phone
/// holds and brings the rest from the account: routes added on the web since,
/// and the routes of other people the runner has bookmarked. Without them it
/// offers [routes] and nothing more.
///
/// Resolves the runner's [RoutePick], or `null` when they close the sheet
/// without choosing.
Future<RoutePick?> pickRoute(
  BuildContext context, {
  required List<cm.Route> routes,
  required DistanceUnit unit,
  cm.Route? selected,
  bool offerNoRoute = true,
  LocalRouteStore? store,
  ApiClient? api,
  bool? turnCues,
  ValueChanged<bool>? onTurnCues,
}) {
  return showModalBottomSheet<RoutePick>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => RoutePickerSheet(
      routes: routes,
      unit: unit,
      selected: selected,
      offerNoRoute: offerNoRoute,
      store: store,
      api: api,
      turnCues: turnCues,
      onTurnCues: onTurnCues,
    ),
  );
}

class RoutePickerSheet extends StatefulWidget {
  final List<cm.Route> routes;
  final DistanceUnit unit;
  final cm.Route? selected;
  final bool offerNoRoute;
  final LocalRouteStore? store;
  final ApiClient? api;

  /// The app's shared offline maps unless a test hands one in.
  final OfflineTilePackStore? packs;

  /// Whether a followed route's turns are spoken, for the Run page's picker;
  /// null draws no switch (another caller, or spoken cues off altogether).
  final bool? turnCues;
  final ValueChanged<bool>? onTurnCues;

  const RoutePickerSheet({
    super.key,
    required this.routes,
    required this.unit,
    this.selected,
    this.offerNoRoute = true,
    this.store,
    this.api,
    this.packs,
    this.turnCues,
    this.onTurnCues,
  });

  @override
  State<RoutePickerSheet> createState() => _RoutePickerSheetState();
}

/// The radio value of the "No route" row; a route id is never empty.
const _noRoute = '';

class _RoutePickerSheetState extends State<RoutePickerSheet> {
  final _searchCtl = TextEditingController();
  late bool? _turnCues = widget.onTurnCues == null ? null : widget.turnCues;

  /// Other people's routes the runner has bookmarked. Each comes without its
  /// line, which is read when it is chosen.
  List<cm.Route> _bookmarks = const [];
  bool _refreshing = false;
  bool _routesFailed = false;
  bool _bookmarksFailed = false;

  /// The bookmark whose line is being read, and whether the last read failed.
  String? _opening;
  bool _lineFailed = false;

  @override
  void initState() {
    super.initState();
    widget.store?.addListener(_onStore);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    widget.store?.removeListener(_onStore);
    _searchCtl.dispose();
    super.dispose();
  }

  void _onStore() {
    if (mounted) setState(() {});
  }

  /// What the phone holds stays listed throughout: a read that fails costs
  /// only what it would have added, and says so.
  Future<void> _refresh() async {
    final api = widget.api;
    final store = widget.store;
    if (api == null || store == null || api.userId == null) return;
    _refreshing = true;
    await Future.wait([_refreshOwn(api, store), _loadBookmarks(api)]);
    if (mounted) setState(() => _refreshing = false);
  }

  Future<void> _refreshOwn(ApiClient api, LocalRouteStore store) async {
    final account = store.account;
    try {
      final page = await api.getRoutes().timeout(kBackendLoadTimeout);
      await store.savePage(page.rows, readFor: account);
    } catch (e) {
      debugPrint('route picker: routes not refreshed: $e');
      if (mounted) setState(() => _routesFailed = true);
      return;
    }
    unawaited(reconcileServerRoutes(api, store).catchError(
        (Object e) => debugPrint('route picker: reconcile failed: $e')));
  }

  Future<void> _loadBookmarks(ApiClient api) async {
    try {
      final marks =
          await api.fetchBookmarkedRoutes().timeout(kBackendLoadTimeout);
      if (mounted) setState(() => _bookmarks = marks);
    } catch (e) {
      debugPrint('route picker: bookmarks not loaded: $e');
      if (mounted) setState(() => _bookmarksFailed = true);
    }
  }

  List<cm.Route> get _own => widget.store?.routes ?? widget.routes;

  /// Follow a bookmarked route: its line as this runner may see it, then the
  /// pick. The sheet stays open on a failure, so another can be chosen.
  Future<void> _openBookmark(cm.Route route) async {
    if (_opening != null) return;
    setState(() {
      _opening = route.id;
      _lineFailed = false;
    });
    try {
      final line = route.waypoints.length >= 2
          ? route.waypoints
          : await widget.api!
              .clipRouteForViewer(route.id)
              .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      if (line.length >= 2) {
        Navigator.pop<RoutePick>(
            context, RoutePicked(route.copyWith(waypoints: line)));
        return;
      }
    } catch (e) {
      debugPrint('route picker: line of ${route.id} not read: $e');
    }
    if (mounted) {
      setState(() {
        _opening = null;
        _lineFailed = true;
      });
    }
  }

  /// Starred first, then by name, case-insensitively; filtered by a name
  /// substring while searching.
  List<cm.Route> _filteredAndSorted(List<cm.Route> routes, String term) {
    final filtered = [
      for (final r in routes)
        if (r.name.toLowerCase().contains(term)) r,
    ];
    filtered.sort((a, b) {
      if (a.isStarred != b.isStarred) return a.isStarred ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return filtered;
  }

  void _choose(String? value) {
    if (value == null) return;
    if (value == _noRoute) {
      Navigator.pop<RoutePick>(context, const NoRoutePicked());
      return;
    }
    if (_opening != null) return;
    final route = _own.where((r) => r.id == value).firstOrNull;
    if (route != null) {
      Navigator.pop<RoutePick>(context, RoutePicked(route));
      return;
    }
    final bookmark = _bookmarks.where((r) => r.id == value).firstOrNull;
    if (bookmark != null) unawaited(_openBookmark(bookmark));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final query = _searchCtl.text.trim();
    final own = _own;
    final ownIds = {for (final r in own) r.id};
    final routes = _filteredAndSorted(own, query.toLowerCase());
    final bookmarks = _filteredAndSorted(
      [
        for (final r in _bookmarks)
          if (!ownIds.contains(r.id)) r,
      ],
      query.toLowerCase(),
    );
    final problems = [
      if (_lineFailed) l10n.routePickerLineFailed,
      if (_routesFailed) l10n.routesSyncFailedOffline,
      if (_bookmarksFailed) l10n.routesBookmarksLoadFailed,
    ];
    final sectioned =
        query.isEmpty &&
        (bookmarks.isNotEmpty || routes.any((r) => r.isStarred));
    final starred = [if (sectioned) ...routes.where((r) => r.isStarred)];
    final rest = [...routes.where((r) => !sectioned || !r.isStarred)];
    final selectedId =
        widget.selected?.id ?? (widget.offerNoRoute ? _noRoute : null);

    Widget header(IconData icon, String label, {Color? color}) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: SectionHeader(icon: icon, label: label, iconColor: color),
    );

    _RouteTile tile(cm.Route r) => _RouteTile(
      route: r,
      unit: widget.unit,
      pinned: widget.store?.isOfflinePinned(r.id) ?? false,
      opening: _opening == r.id,
      packs: widget.packs,
    );

    return RadioGroup<String>(
      groupValue: selectedId,
      onChanged: _choose,
      child: SheetScaffold.expanding(
        padding: EdgeInsets.zero,
        title: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(l10n.routePickerTitle),
        ),
        pinned: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: AppSearchField(
            key: const ValueKey('route-picker-search'),
            controller: _searchCtl,
            hint: l10n.routePickerSearchHint,
            clearTooltip: l10n.commonClearSearch,
            onChanged: (_) => setState(() {}),
          ),
        ),
        slivers: [
          SliverList.list(
            children: [
              // Its height is held, so the rows do not move under a thumb.
              SizedBox(
                height: ProgressBar.height,
                child: _refreshing
                    ? const ProgressBar(
                        key: ValueKey('route-picker-refreshing'),
                        value: null,
                      )
                    : null,
              ),
              if (_turnCues case final on?)
                SwitchListTile(
                  key: const ValueKey('run-route-turn-cues'),
                  title: Text(l10n.prefTurnByTurnCues),
                  value: on,
                  onChanged: (v) {
                    setState(() => _turnCues = v);
                    widget.onTurnCues?.call(v);
                  },
                ),
              for (final problem in problems)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      problem,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ),
                ),
              if (widget.offerNoRoute)
                RadioListTile<String>(
                  key: const ValueKey('route-picker-no-route'),
                  value: _noRoute,
                  title: Text(l10n.routePickerNoRoute),
                ),
              if (starred.isNotEmpty)
                header(
                  Icons.star,
                  l10n.routePickerStarredHeader,
                  color: AppSemanticColors.of(context).crown,
                ),
              for (final r in starred) tile(r),
              if (sectioned && rest.isNotEmpty)
                header(Icons.route, l10n.routePickerAllRoutesHeader),
              for (final r in rest) tile(r),
              if (bookmarks.isNotEmpty)
                header(Icons.bookmark, l10n.routePickerBookmarkedHeader),
              for (final r in bookmarks) tile(r),
            ],
          ),
          if (routes.isEmpty && bookmarks.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Center(
                  child: Text(
                    query.isEmpty
                        ? l10n.routePickerEmptyNoRoutes
                        : l10n.routePickerEmptyNoMatch(query),
                    key: const ValueKey('route-picker-empty'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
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

class _RouteTile extends StatelessWidget {
  final cm.Route route;
  final DistanceUnit unit;

  /// Saved for offline: the tile then says how much of its map is here.
  final bool pinned;

  /// Its line is being read before it can be followed.
  final bool opening;
  final OfflineTilePackStore? packs;

  const _RouteTile({
    required this.route,
    required this.unit,
    required this.pinned,
    required this.opening,
    this.packs,
  });

  @override
  Widget build(BuildContext context) {
    final distance = Text(UnitFormat.distance(route.distanceMetres, unit));
    return RadioListTile<String>(
      key: ValueKey('route-picker-route-${route.id}'),
      value: route.id,
      title: Text(route.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: pinned
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                distance,
                OfflinePackStatusRow(
                  routeId: route.id,
                  line: route.waypoints,
                  packs: packs,
                ),
              ],
            )
          : distance,
      secondary: opening
          ? const SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : route.isStarred
          ? Icon(Icons.star, color: AppSemanticColors.of(context).crown)
          : null,
    );
  }
}
