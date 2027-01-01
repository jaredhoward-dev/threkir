import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        ActiveFilter,
        AppInsets,
        AppSearchField,
        AppSemanticColors,
        AppSpace,
        ChoiceChipOption,
        EmptyState,
        FilterBar,
        FilterToggle,
        HubMenuItem,
        HubSelection,
        HubTabBody,
        ListSkeleton,
        ListSummary,
        SelectionHint,
        showFilterSheet,
        wrappingChoiceChip;

import '../widgets/grisnir_moments.dart';
import '../map_browse.dart' show MapLayerId;
import '../widgets/explore_map_chrome.dart';
import '../auth_change_aware.dart';
import '../auth_error.dart';
import '../catalogue_browse.dart' show compareFoldedNames, fold;
import '../l10n/gen/app_localizations.dart';
import '../distance_bucket_label.dart';
import '../explore_viewport.dart' show DistanceBucket, distanceBucketBounds;
import '../fab_clearance.dart';
import '../foreign_row_cleanup.dart' show confirmHeldByNamedOwner;
import '../l10n/sentence_join.dart' show withoutFinalStop;
import '../local_route_store.dart';
import '../local_run_store.dart';
import '../map_view_memory.dart' show lastRunStart;
import '../offline_store_wipe.dart' show kRoutesFiltersKey;
import '../official_distance.dart';
import '../preferences.dart';
import '../route_file_import.dart';
import '../server_route_reconcile.dart';
import '../routes_views.dart';
import '../social_service.dart';
import '../backend_timeout.dart';
import '../widgets/error_state.dart';
import '../widgets/route_track_preview.dart';
import '../widgets/sheet_note.dart';
import '../widgets/unplaced_routes_sheet.dart';
import 'explore_screen.dart';
import 'global_segments_screen.dart';
import 'route_builder_screen.dart';
import 'route_detail_screen.dart';
import '../widgets/tab_view_bar.dart';
import '../widgets/top_banner.dart';
import '../screen_names.dart';
import '../widgets/confirm_destructive.dart';

export '../routes_views.dart' show RoutesShow;

/// Page size for the cloud fetch + visible-list window. Same value as
/// runs_screen — `docs/architecture/conventions.md § Pagination` makes consistency
/// across surfaces a load-bearing rule.
const int _kRoutesPageSize = 20;


enum _RouteSort { newest, longest, shortest, mostRun, az }

enum _SurfaceFilter { any, road, trail, mixed }

/// True when the Load-more button should render at the bottom of the
/// routes list — either the merged local+bookmark superset has more
/// rows beyond `visibleCount`, or the cloud might have older owned
/// routes. Pure helper kept top-level so unit tests can assert the
/// boundary conditions without mounting the screen. Mirrors
/// `shouldShowRunsLoadMore` in runs_screen.dart.
@visibleForTesting
bool shouldShowRoutesLoadMore({
  required int visibleCount,
  required int totalCount,
  required bool remoteHasMore,
  required bool apiSignedIn,
}) {
  if (visibleCount < totalCount) return true;
  return remoteHasMore && apiSignedIn;
}

/// The Routes tab: My routes, Explore routes and Explore segments, switched
/// by one menu (issue #1374, owner decision 1; decisions § 2611).
///
/// Mine is the route library, imported and synced routes plus the ones the
/// runner saved, kept a list because people know their own routes by name.
/// Explore routes is the Explore map with its layers, and Segments the
/// segment catalogue as a list whose Map opens that map; the catalogue was a
/// Fitness tab of its own until then. Each view keeps its own controls and
/// state while another is showing, and only Mine has a primary action (Build,
/// or Import with no api client).
class RoutesScreen extends StatefulWidget {
  final ApiClient? apiClient;
  final LocalRouteStore routeStore;
  /// Where a new route's map opens, and the device's tracks for Explore's
  /// "Where you've run" (issue #239).
  final LocalRunStore? runStore;
  final Preferences preferences;
  /// Optional social service. Threaded into [RouteBuilderScreen] so
  /// the SaveRouteDialog can show a "Save to" picker populated with
  /// the user's clubs. When null, the picker is hidden and saved
  /// routes go to the user's personal library (existing behaviour).
  final SocialService? social;

  /// Which view is showing, held by the shell beside the hub's selected tab
  /// so a link can open Explore on Segments without pushing a copy
  /// (`fitness_surface_requests.dart`). Null where the screen owns one,
  /// starting at [initialShow].
  final ValueNotifier<RoutesShow>? show;
  final RoutesShow initialShow;

  const RoutesScreen({
    super.key,
    this.apiClient,
    required this.routeStore,
    this.runStore,
    required this.preferences,
    this.social,
    this.show,
    this.initialShow = RoutesShow.mine,
  });

  @override
  State<RoutesScreen> createState() => RoutesScreenState();
}

class RoutesScreenState extends State<RoutesScreen> with AuthChangeAware {
  bool _syncing = false;
  /// Set while one of the two FABs has its one-shot surface open — the builder
  /// route or the file picker. Both disable: a second tap during the push
  /// transition stacked a duplicate builder, so saving in the top one popped
  /// onto an empty second one and read as a discarded save.
  bool _actionBusy = false;
  // Set when the initial remote fetch fails or times out. Only surfaced as a
  // full ErrorState when there are no cached routes to fall back on — a stale
  // cache still renders, with the failure shown as a banner instead.
  bool _fetchError = false;
  List<cm.Route> _bookmarks = const [];

  /// How many merged rows the list reveals. Resets to one page when
  /// the filter state changes so a narrowed view starts at page 1.
  int _visibleCount = _kRoutesPageSize;
  bool _loadingMore = false;
  bool _remoteHasMore = true;

  /// The cursor after the last route the server returned — the server's own
  /// values, so a `created_at` keeps its microseconds and the next page starts
  /// exactly after it. Null until the first page lands, which makes a load
  /// more before then read the first page.
  List<Object?>? _remoteNext;

  // Filter state — mirrors the web `/routes` toolbar. The
  // post-filter list feeds the visible-window paging.
  String _search = '';
  final _searchCtl = TextEditingController();
  _SurfaceFilter _surfaceFilter = _SurfaceFilter.any;
  DistanceBucket _distanceFilter = DistanceBucket.any;
  _RouteSort _sort = _RouteSort.newest;
  bool _starredOnly = false;

  bool _selecting = false;
  final Set<String> _selected = <String>{};
  bool _deleting = false;

  /// One-shot: the cursor-paged owned fetch only has the first page in
  /// memory, so a client-side `is_starred` filter would only ever surface
  /// the starred routes that happen to sit on page 1. When the Starred
  /// filter is engaged we pull the user's full starred set server-side
  /// once so every starred route is present, not just the first page's.
  bool _starredLoaded = false;

  /// The starred read failed, so the Starred view may be missing some.
  bool _starredFailed = false;

  /// Goes up when the account changes, so an answer read for the one before
  /// says nothing about this one's list.
  int _accountTurn = 0;

  late final ValueNotifier<RoutesShow> _show =
      widget.show ?? ValueNotifier(widget.initialShow);

  /// The Explore chip last shown, so the Explore chip of the view row
  /// returns to it.
  late RoutesShow _explore =
      _show.value.isExplore ? _show.value : RoutesShow.routes;

  /// The Explore bodies are built the first time they are shown and kept
  /// from then on, so a runner who never opens Explore never fetches it.
  late final Set<RoutesShow> _opened = {_show.value};

  void _onShow() {
    final show = _show.value;
    if (show.isExplore) _explore = show;
    _opened.add(show);
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _show.addListener(_onShow);
    widget.routeStore.addListener(_onChange);
    widget.preferences.addListener(_onChange);
    _fetchRemoteRoutes();
    _fetchBookmarks();
    _hydrateFilters();
  }

  @override
  void dispose() {
    _show.removeListener(_onShow);
    if (widget.show == null) _show.dispose();
    widget.routeStore.removeListener(_onChange);
    widget.preferences.removeListener(_onChange);
    _searchCtl.dispose();
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  /// Pull every starred route the user owns (server-side `is_starred`
  /// filter) so the Starred toggle isn't limited to whatever starred
  /// routes happened to be on the first cursor page. Idempotent.
  Future<void> _ensureStarredLoaded() async {
    if (_starredLoaded) return;
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    final account = widget.routeStore.account;
    final turn = _accountTurn;
    if (_starredFailed) setState(() => _starredFailed = false);
    try {
      final starred = await api
          .getRoutes(starredOnly: true, limit: 500)
          .timeout(kBackendLoadTimeout);
      await widget.routeStore.savePage(starred.rows, readFor: account);
      if (!mounted || turn != _accountTurn) return;
      setState(() => _starredLoaded = true);
    } catch (e) {
      debugPrint('fetch starred routes failed: $e');
      if (mounted && turn == _accountTurn) {
        setState(() => _starredFailed = true);
      }
    }
  }

  Future<void> _fetchBookmarks() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    final turn = _accountTurn;
    try {
      final marks =
          await api.fetchBookmarkedRoutes().timeout(kBackendLoadTimeout);
      if (!mounted || turn != _accountTurn) return;
      setState(() => _bookmarks = marks);
    } catch (e) {
      // The owned list still renders; the bookmarks already shown stay.
      debugPrint('Fetch bookmarked routes failed: $e');
      if (mounted && turn == _accountTurn) {
        showTopBanner(
            context, AppLocalizations.of(context).routesBookmarksLoadFailed);
      }
    }
  }

  Future<void> _fetchRemoteRoutes() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) return;
    setState(() {
      _syncing = true;
      _fetchError = false;
    });
    final account = widget.routeStore.account;
    final turn = _accountTurn;
    try {
      // Initial sync pulls only the first page — older routes flow in
      // through Load more. Cap mirrors `_kRoutesPageSize` so a returning
      // user sees the same shape as the web `/routes` first paint.
      final page = await api
          .getRoutes(limit: _kRoutesPageSize)
          .timeout(kBackendLoadTimeout);
      await widget.routeStore.savePage(page.rows, readFor: account);
      if (!mounted || turn != _accountTurn) return;
      setState(() {
        _remoteNext = page.next;
        _remoteHasMore = page.next != null;
      });
      unawaited(reconcileServerRoutes(api, widget.routeStore).catchError(
          (Object e) => debugPrint('Route reconcile failed: $e')));
    } catch (e) {
      debugPrint('Fetch routes failed: $e');
      if (mounted && turn == _accountTurn) {
        setState(() => _fetchError = true);
        showTopBanner(
            context, AppLocalizations.of(context).routesSyncFailedOffline);
      }
    } finally {
      if (mounted && turn == _accountTurn) setState(() => _syncing = false);
    }
  }

  /// Reveal the next page. Same two-layer shape as runs_screen: bump
  /// the local visibility window first, only hit the cloud once we've
  /// shown everything cached.
  Future<void> _loadMore() async {
    if (_loadingMore) return;
    final owned = widget.routeStore.routes;
    final ownedIds = {for (final r in owned) r.id};
    final mergedCount =
        owned.length + _bookmarks.where((b) => !ownedIds.contains(b.id)).length;

    if (_visibleCount < mergedCount) {
      setState(() => _visibleCount += _kRoutesPageSize);
      // After revealing locally, opportunistically fetch the next cloud
      // page if we just hit the bottom and the cloud might have more.
      if (_visibleCount >= mergedCount && _remoteHasMore) {
        await _fetchOlderFromRemote();
      }
      return;
    }

    if (_remoteHasMore) {
      await _fetchOlderFromRemote();
    }
  }

  Future<void> _fetchOlderFromRemote() async {
    final api = widget.apiClient;
    if (api == null || api.userId == null) {
      if (mounted) setState(() => _remoteHasMore = false);
      return;
    }

    setState(() => _loadingMore = true);
    final account = widget.routeStore.account;
    final turn = _accountTurn;
    try {
      // The cursor is the last row the SERVER returned, not the store's last
      // route: the store keeps insertion order and also holds the starred
      // routes `_ensureStarredLoaded` pulled from anywhere in the history, so
      // its last row can sit pages past where this list has read, and a
      // `created_at` round-tripped through DateTime loses the server's
      // microseconds.
      final page = await api
          .getRoutes(
            limit: _kRoutesPageSize,
            after: _remoteNext,
          )
          .timeout(kBackendLoadTimeout);
      await widget.routeStore.savePage(page.rows, readFor: account);
      if (!mounted || turn != _accountTurn) return;
      setState(() {
        _remoteNext = page.next;
        _remoteHasMore = page.next != null;
        _visibleCount += _kRoutesPageSize;
      });
    } catch (e) {
      debugPrint('Load more routes failed: $e');
      if (mounted && turn == _accountTurn) {
        showTopBanner(
            context, AppLocalizations.of(context).routesLoadMoreFailed);
      }
    } finally {
      if (mounted && turn == _accountTurn) {
        setState(() => _loadingMore = false);
      }
    }
  }

  /// Restore filter state from SharedPreferences. Best-effort — a
  /// malformed blob is ignored and defaults stand. Mirrors the web
  /// app's runs/routes hydration shape.
  Future<void> _hydrateFilters() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(kRoutesFiltersKey);
      if (raw == null || !mounted) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final search = j['search'];
      final surface = j['surface'];
      final distance = j['distance'];
      final sort = j['sort'];
      final starred = j['starredOnly'];
      setState(() {
        if (search is String) {
          _search = search;
          _searchCtl.text = search;
        }
        if (surface is String) {
          _surfaceFilter = _SurfaceFilter.values.firstWhere(
            (e) => e.name == surface,
            orElse: () => _SurfaceFilter.any,
          );
        }
        if (distance is String) {
          _distanceFilter = DistanceBucket.values.firstWhere(
            (e) => e.name == distance,
            orElse: () => DistanceBucket.any,
          );
        }
        if (sort is String) {
          _sort = _RouteSort.values.firstWhere(
            (e) => e.name == sort,
            orElse: () => _sort,
          );
        }
        if (starred is bool) _starredOnly = starred;
        // Reset paging — the filtered list might be smaller.
        _visibleCount = _kRoutesPageSize;
      });
      // Restored into the Starred view → make sure the full starred set
      // is loaded, not just whatever sits on the first cursor page.
      if (_starredOnly) _ensureStarredLoaded();
    } catch (_) {
      // Corrupt blob; leave defaults.
    }
  }

  void _persistFilters() {
    SharedPreferences.getInstance().then((p) {
      p.setString(
        kRoutesFiltersKey,
        jsonEncode({
          'search': _search,
          'surface': _surfaceFilter.name,
          'distance': _distanceFilter.name,
          'sort': _sort.name,
          'starredOnly': _starredOnly,
        }),
      );
    }).catchError((Object _) {
      // L4 best-effort — never escalate.
    });
  }

  bool _filtersActive() =>
      _search.trim().isNotEmpty ||
      _surfaceFilter != _SurfaceFilter.any ||
      _distanceFilter != DistanceBucket.any ||
      _starredOnly;

  /// Snapshot of route IDs that LocalRouteStore considers synced
  /// (cloud-confirmed via the SyncService drain). Used by the list
  /// renderer to flip the "Will sync" badge on locally-built routes
  /// that haven't yet been pushed.
  Set<String> _syncedOwnedIds() {
    // unsyncedRoutes is the source of truth; flip it to the synced
    // set by diffing against everything the local store knows about.
    final unsyncedIds = {
      for (final r in widget.routeStore.unsyncedRoutes) r.id,
      for (final e in widget.routeStore.pendingEdits) e.route.id,
    };
    return {
      for (final r in widget.routeStore.routes)
        if (!unsyncedIds.contains(r.id)) r.id,
    };
  }


  @override
  ApiClient? get authApi => widget.apiClient;

  /// The search and filters are the last account's; so is what they leave in
  /// the preferences, which the sign-out removes.
  @override
  void onAccountLeft() {
    _resetFilters();
    _clearSelection();
  }

  @override
  void onAuthUserChanged(String? userId) {
    setState(() {
      _accountTurn++;
      _bookmarks = const [];
      _remoteNext = null;
      _remoteHasMore = true;
      _starredLoaded = false;
      _starredFailed = false;
      _syncing = false;
      _loadingMore = false;
      _fetchError = false;
      _deleting = false;
    });
    if (userId == null) return;
    _fetchRemoteRoutes();
    _fetchBookmarks();
    if (_starredOnly) _ensureStarredLoaded();
  }

  void _clearFilters() {
    _resetFilters();
    _persistFilters();
  }

  void _resetFilters() {
    _searchCtl.clear();
    setState(() {
      _search = '';
      _surfaceFilter = _SurfaceFilter.any;
      _distanceFilter = DistanceBucket.any;
      _starredOnly = false;
      _visibleCount = _kRoutesPageSize;
    });
  }

  bool _inDistanceBucket(double metres) {
    final bounds = distanceBucketBounds(_distanceFilter, _useMiles);
    final min = bounds.min;
    final max = bounds.max;
    return (min == null || metres >= min) && (max == null || metres < max);
  }

  bool get _useMiles => activeDistanceUnit == cm.DistanceUnit.mi;

  /// Apply the current filter + sort to the merged owned + bookmarks
  /// list. Pure pass over the input — no setState, no I/O.
  List<cm.Route> _filteredAndSorted(List<cm.Route> all) {
    // Folded on BOTH sides of the comparison, never `toLowerCase`. The two
    // runtimes' own lower-case answers differ at 466 code points, and the one
    // reachable in Latin text is U+0130: this side's simple mapping turns
    // `İstanbul Loop` into `istanbul loop`, while a browser emits `i` plus a
    // combining dot and does NOT match `istanbul`. So the same route was
    // findable by typing `istanbul` here and not on the web (decisions
    // § 1337). Folding also strips the accent, which is what lets `zurich`
    // reach `Zürich Loop` from a keyboard without one.
    final q = fold(_search.trim());
    Iterable<cm.Route> stream = all;
    if (_starredOnly) stream = stream.where((r) => r.isStarred);
    if (_surfaceFilter != _SurfaceFilter.any) {
      stream = stream.where((r) => r.surface == _surfaceFilter.name);
    }
    if (_distanceFilter != DistanceBucket.any) {
      stream = stream.where((r) => _inDistanceBucket(_shownM(r)));
    }
    if (q.isNotEmpty) {
      stream = stream.where((r) => fold(r.name).contains(q));
    }
    final out = stream.toList();
    switch (_sort) {
      case _RouteSort.newest:
        out.sort((a, b) {
          final ax = a.createdAt;
          final bx = b.createdAt;
          if (ax == null && bx == null) return 0;
          if (ax == null) return 1;
          if (bx == null) return -1;
          return bx.compareTo(ax);
        });
      case _RouteSort.longest:
        out.sort((a, b) => _shownM(b).compareTo(_shownM(a)));
      case _RouteSort.shortest:
        out.sort((a, b) => _shownM(a).compareTo(_shownM(b)));
      case _RouteSort.mostRun:
        out.sort((a, b) => b.runCount.compareTo(a.runCount));
      case _RouteSort.az:
        out.sort((a, b) => compareFoldedNames(a.name, a.id, b.name, b.id));
    }
    return out;
  }

  // ── Selection mode ────────────────────────────────────────────────
  //
  // Mirrors the runs_screen pattern: long-press a route to enter
  // selection, tap to add/remove, then bulk-delete. The selection state is
  // an inline banner at the top of the body rather than a replacement
  // AppBar, so the `embedded: true` path stays viable for a host that owns
  // the chrome — replacing a host's AppBar would mean plumbing selection
  // state up into it.

  void _enterSelection(String firstId) {
    setState(() {
      _selecting = true;
      _selected
        ..clear()
        ..add(firstId);
    });
  }

  void _toggleSelection(String id) {
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
        if (_selected.isEmpty) _selecting = false;
      } else {
        _selected.add(id);
      }
    });
  }

  void _clearSelection() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _selectAllOwnedVisible(List<cm.Route> visible, Set<String> ownedIds) {
    setState(() {
      _selected
        ..clear()
        ..addAll(visible.where((r) => ownedIds.contains(r.id)).map((r) => r.id));
    });
  }

  Future<void> _deleteSelected() async {
    final count = _selected.length;
    if (count == 0) return;
    final l10n = AppLocalizations.of(context);
    final turn = _accountTurn;
    final ok = await confirmDestructive(
      context,
      title: l10n.routesDeleteConfirmTitle(count),
      body: l10n.routesDeleteConfirmBody,
      confirmLabel: l10n.routeDetailDelete,
    );
    if (!ok) return;
    if (!mounted) return;
    if (turn != _accountTurn) {
      showTopBanner(context, l10n.deleteAfterSignOut);
      return;
    }
    setState(() => _deleting = true);
    final store = widget.routeStore;
    final ids = {for (final id in _selected) store.currentRouteId(id)};
    final unsent = {
      for (final id in ids)
        if (store.holdsUnsent(id) || store.syncedOnlyPresumed(id)) id,
    };
    final failedIds = <String>{};
    final refusedIds = <String>{};
    final api = widget.apiClient;
    final owner = api?.userId;
    bool accountLeft() => api?.userId != owner;
    final phoneOnly = <String>{};
    if (api != null && owner != null) {
      // Another member's club route is the server's to delete once it is seen
      // to hold it. Not asked, it would go here alone and be called deleted.
      var stalled = false;
      for (final route in store.presumedForeign) {
        if (!unsent.contains(route.id)) continue;
        if (stalled) {
          refusedIds.add(route.id);
          continue;
        }
        try {
          if (await confirmHeldByNamedOwner(api, store, route,
              userId: owner)) {
            unsent.remove(route.id);
          } else {
            phoneOnly.add(route.id);
          }
        } catch (e) {
          debugPrint('who holds route ${route.id} is unknown: $e');
          refusedIds.add(route.id);
          stalled = e is TimeoutException;
        }
      }
      for (final id in ids.difference(unsent)) {
        if (accountLeft()) {
          failedIds.add(id);
          continue;
        }
        try {
          await api.deleteRoute(id);
          // Sent without the owner's session it deletes nothing, and says so
          // of a route the sender cannot see as if it were gone.
          if (accountLeft()) failedIds.add(id);
        } on RouteDeleteRefusedException {
          // Terminal: queueing it would retry a delete the server refuses
          // forever. The local copy stays, and the banner counts it failed.
          (accountLeft() ? failedIds : refusedIds).add(id);
        } catch (e) {
          debugPrint('deleteRoute failed for $id: $e');
          failedIds.add(id);
        }
      }
    }
    // Its erasure has taken them, and a queued delete would name it.
    if (store.isErased(owner)) return;
    final ok2 = ids.difference(failedIds).difference(refusedIds);
    if (accountLeft()) {
      // One the next account has saved since is its own.
      ok2.removeWhere((id) => !{'', owner}.contains(store.ownerTag(id)));
    }
    if (ok2.isNotEmpty) {
      await store.deleteAsked(ok2, ownerUserId: owner, notAsked: unsent);
    }
    if (failedIds.isNotEmpty) {
      // Queue the failed ids for retry so a partial-delete failure
      // isn't abandoned — SyncService drains this on its usual triggers
      // (foreground, connectivity-on, startup). Stamped with the
      // user who confirmed the delete so a sign-out → other-user sign-in
      // doesn't drain User A's pending deletes under User B's session. See
      // `docs/architecture/decisions.md § 67` for the owner-tag design.
      await widget.routeStore.markManyPendingRemoteDelete(
        failedIds,
        ownerUserId: owner,
      );
    }
    final onlyHere = ok2.intersection(phoneOnly).length;
    final gone = ok2.length - onlyHere;
    String said(String deleted) => onlyHere == 0
        ? deleted
        : l10n.commonSentencePair(
            withoutFinalStop(deleted), l10n.routesDeletePhoneOnly(onlyHere));
    if (!mounted) return;
    // After a change of account the selection is the next one's.
    if (turn == _accountTurn) {
      setState(() {
        _selecting = false;
        _selected.clear();
        _deleting = false;
      });
    }
    if (accountLeft() && failedIds.isNotEmpty) {
      showTopBanner(context,
          said(l10n.routesDeleteAccountChanged(gone, failedIds.length)),
          duration: kTopBannerMaxDuration);
    } else if (failedIds.isNotEmpty || refusedIds.isNotEmpty) {
      showTopBanner(
        context,
        said(l10n.routesDeletePartial(
            gone, failedIds.length + refusedIds.length)),
      );
    } else {
      showTopBanner(
        context,
        gone == 0 && onlyHere > 0
            ? l10n.routesDeletePhoneOnly(onlyHere)
            : said(l10n.routesDeleteDone(count - onlyHere)),
      );
    }
  }

  HubSelection _selectionBar({
    required List<cm.Route> visible,
    required Set<String> ownedIds,
  }) {
    final l10n = AppLocalizations.of(context);
    final ownedVisibleIds =
        visible.where((r) => ownedIds.contains(r.id)).map((r) => r.id).toSet();
    final allSelected = ownedVisibleIds.isNotEmpty &&
        ownedVisibleIds.difference(_selected).isEmpty;
    return HubSelection(
      title: l10n.routesSelectionTitle(_selected.length),
      closeTooltip: l10n.routeBuilderCancel,
      onClose: _deleting ? null : _clearSelection,
      actions: [
        IconButton(
          icon: Icon(allSelected ? Icons.deselect : Icons.select_all),
          tooltip: allSelected
              ? l10n.historyClearSelectionTooltip
              : l10n.historySelectAllTooltip,
          onPressed: _deleting
              ? null
              : (allSelected
                  ? () => setState(() => _selected.clear())
                  : () => _selectAllOwnedVisible(visible, ownedIds)),
        ),
        IconButton(
          icon: _deleting
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.delete_outline),
          tooltip: l10n.historyDeleteTooltip,
          onPressed:
              (_selected.isEmpty || _deleting) ? null : _deleteSelected,
        ),
      ],
    );
  }

  Future<void> _toggleStar(cm.Route shown) async {
    final store = widget.routeStore;
    final route = store.currentRoute(shown);
    final next = !route.isStarred;
    final api = widget.apiClient;
    final pushed = api != null &&
        api.userId != null &&
        !store.unsyncedRoutes.any((r) => r.id == route.id);
    await store.editRoute(route.id, isStarred: next, pushed: pushed);
    // Signed out, or a route not pushed yet: the next sync carries the star.
    if (!pushed) return;
    try {
      await api.setRouteStar(route.id, next);
    } catch (e) {
      debugPrint('routes star update failed: $e');
      await store.editRoute(route.id, isStarred: !next, pushed: true);
      if (mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).routesStarUpdateFailed(friendlyError(AppLocalizations.of(context), e)));
      }
    }
  }

  Future<void> _importFile() async {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    try {
      await pickAndImportRouteFile(context, widget.routeStore);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _openBuilder() async {
    final api = widget.apiClient;
    if (api == null || _actionBusy) return;
    setState(() => _actionBusy = true);
    try {
      final created = await Navigator.of(context).push<cm.Route>(
        MaterialPageRoute(
          settings: ScreenName.routeBuilder.settings,
          builder: (_) => RouteBuilderScreen(
            apiClient: api,
            routeStore: widget.routeStore,
            social: widget.social,
          ),
        ),
      );
      if (created != null && mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).routesSaved(created.name));
      }
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final show = _show.value;
    RoutesExploreChrome chrome(RoutesShow view) => RoutesExploreChrome(
          views: ({required last}) => _viewBar(l10n, last: last),
          showing: show == view,
        );
    return IndexedStack(
      index: show.index,
      sizing: StackFit.expand,
      children: [
        _buildMine(context),
        if (_opened.contains(RoutesShow.routes))
          ExploreScreen(
            key: const PageStorageKey('routes-explore-routes'),
            apiClient: widget.apiClient,
            preferences: widget.preferences,
            chrome: chrome(RoutesShow.routes),
            runStore: widget.runStore,
            initialLayers: const [MapLayerId.routes],
            onBuildRoute: widget.apiClient == null ? null : _openBuilder,
            lastRunStart: lastRunStart(widget.runStore),
          )
        else
          const SizedBox.shrink(),
        if (_opened.contains(RoutesShow.segments))
          GlobalSegmentsScreen(
            key: const PageStorageKey('routes-explore-segments'),
            api: widget.apiClient,
            preferences: widget.preferences,
            chrome: chrome(RoutesShow.segments),
          )
        else
          const SizedBox.shrink(),
      ],
    );
  }

  /// My routes · Explore · Segments, the chips Races & courses has, at the
  /// top of every view (decisions § 3162).
  FilterBar _viewBar(AppLocalizations l10n, {required bool last}) =>
      tabViewBar<RoutesShow>(
        context: context,
        key: const ValueKey('routes-view-bar'),
        label: l10n.racesShowGroup,
        options: [
          ChoiceChipOption(
              value: RoutesShow.mine, label: l10n.exploreMapViewMine),
          ChoiceChipOption(value: RoutesShow.routes, label: l10n.exploreTitle),
          ChoiceChipOption(
              value: RoutesShow.segments, label: l10n.runSurfaceTabSegments),
        ],
        selected: _show.value,
        onSelected: (v) => _show.value = v,
        last: last,
      );

  Widget _buildMine(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final unit = widget.preferences.unit;
    final owned = widget.routeStore.routes;
    final ownedIds = {for (final r in owned) r.id};
    final mergedRoutes = <cm.Route>[
      ...owned,
      ..._bookmarks.where((b) => !ownedIds.contains(b.id)),
    ];
    // Filter pass first; pagination is computed against the filtered
    // list (a search of "trail" with 30 matches still pages 20 at a
    // time rather than locking the whole library to the screen).
    final filtered = _filteredAndSorted(mergedRoutes);
    final routes = filtered.length <= _visibleCount
        ? filtered
        : filtered.sublist(0, _visibleCount);
    final showLoadMore = shouldShowRoutesLoadMore(
      visibleCount: _visibleCount,
      totalCount: filtered.length,
      remoteHasMore: _remoteHasMore,
      apiSignedIn: widget.apiClient?.userId != null,
    );
    final emptyAfterFilter =
        mergedRoutes.isNotEmpty && filtered.isEmpty;
    final starredUnread = _starredOnly &&
        !_starredLoaded &&
        widget.apiClient?.userId != null;
    final unplaced = widget.routeStore.unplacedRoutes.length;

    final body = mergedRoutes.isEmpty && _fetchError && !_syncing
        ? AppErrorState(
            message: l10n.routesLoadErrorRetry,
            onRetry: _fetchRemoteRoutes,
          )
        // The first sync of an empty library has nothing to say yet: "No
        // routes yet" would be a guess.
        : mergedRoutes.isEmpty && _syncing
        ? ListSkeleton(label: l10n.commonLoading)
        : mergedRoutes.isEmpty
          // Build and Import are behind the ⋮, so the state carries the one
          // a new runner wants as its button. Without an api client there is
          // nothing to build against, so that is Import, and the body names
          // Import alone. Public routes opens Explore, where a runner with no
          // routes of their own goes next.
          ? EmptyState(
              icon: Icons.route,
              illustration: grisnirWaitingOrNull(),
              title: l10n.routesEmptyTitle,
              body: widget.apiClient == null
                  ? l10n.routesEmptyBodyImportOnly
                  : l10n.routesEmptyBody,
              ctaLabel: widget.apiClient == null
                  ? l10n.routesImport
                  : l10n.routesBuild,
              ctaIcon: widget.apiClient == null
                  ? Icons.upload_file
                  : Icons.add_location_alt,
              onCta: widget.apiClient == null ? _importFile : _openBuilder,
              footer: TextButton.icon(
                key: const ValueKey('routes-empty-explore'),
                icon: const Icon(Icons.explore),
                label: Text(l10n.routesPublicRoutes),
                onPressed: () => _show.value = _explore,
              ),
            )
          : ListView.builder(
              // Clears the centre button and the navigation bar, so the last
              // route's star button can scroll out from under both.
              padding: EdgeInsets.fromLTRB(AppInsets.gutter, AppSpace.sm,
                  AppInsets.gutter, listEndClearance(context)),
              itemCount: 1 +
                  (emptyAfterFilter ? 1 : routes.length) +
                  (showLoadMore && !emptyAfterFilter ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _countRow(l10n,
                          visible: routes.length, total: mergedRoutes.length),
                      if (starredUnread && _starredFailed)
                        AppErrorState.inline(
                          key: const ValueKey('routes-starred-error'),
                          message: l10n.routesLoadErrorRetry,
                          onRetry: _ensureStarredLoaded,
                        ),
                      // Long-press is the only way into multi-select, so it
                      // needs saying. Suppressed once selecting (the app bar
                      // has taken over the surface) and when nothing on
                      // screen is selectable — only OWNED routes are.
                      if (!_selecting &&
                          routes.any((r) => ownedIds.contains(r.id)))
                        SelectionHint(label: l10n.routesSelectionHint),
                    ],
                  );
                }
                if (emptyAfterFilter && starredUnread && index == 1) {
                  return _starredFailed
                      ? const SizedBox.shrink()
                      : ListSkeleton.section(
                          label: l10n.commonLoading, rows: 3);
                }
                if (emptyAfterFilter && index == 1) {
                  return EmptyState(
                    icon: Icons.filter_alt_off,
                    title: l10n.routesNoMatch,
                    ctaLabel: l10n.routesClearFilters,
                    ctaIcon: Icons.filter_alt_off,
                    onCta: _clearFilters,
                  );
                }
                final routeIndex = index - 1;
                if (showLoadMore && routeIndex == routes.length) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: _loadingMore
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : OutlinedButton.icon(
                              onPressed: _loadMore,
                              icon: const Icon(Icons.expand_more),
                              label: Text(l10n.routesLoadMore(_kRoutesPageSize)),
                            ),
                    ),
                  );
                }
                final route = routes[routeIndex];
                final isOwned = ownedIds.contains(route.id);
                // Locally-built routes (created via the in-app
                // builder while offline / before the next sync
                // cycle) carry a "Will sync" badge so the user sees
                // their status at a glance. Only OWNED routes can
                // be unsynced — bookmarked rows are server-pulled.
                final isUnsynced = isOwned &&
                    !ownedIds.intersection(_syncedOwnedIds()).contains(route.id);
                final isOfflinePinned =
                    widget.routeStore.isOfflinePinned(route.id);
                final isSelected = _selected.contains(route.id);
                return ExploreListCard(
                  key: ValueKey('mine-route-${route.id}'),
                  selecting: _selecting && isOwned,
                  selected: isSelected,
                  onLongPress: isOwned && !_selecting
                      ? () => _enterSelection(route.id)
                      : null,
                  // The shape on the left and the whole name beside it, the
                  // card Explore's list draws (decisions § 2611); bookmarked
                  // rows are other people's, so the preview goes through
                  // clip_route_for_viewer (decisions § 33).
                  thumbnail: route.waypoints.length >= 2 &&
                          widget.apiClient != null
                      ? RouteTrackPreview(
                          routeId: route.id,
                          waypoints: route.waypoints,
                          ownerUserId: route.userId,
                          api: widget.apiClient!,
                          aspect: 1,
                        )
                      : Icon(
                          isOwned ? Icons.route : Icons.bookmark,
                          color: theme.colorScheme.secondary,
                        ),
                  name: route.name,
                  official: route.official,
                  // Public routes carry a globe beside the name, so the
                  // visibility stays visible without a second subtitle row.
                  badge: route.isPublic
                      ? Icon(
                          Icons.public,
                          size: 16,
                          color: theme.colorScheme.primary,
                        )
                      : null,
                  // Distance and elevation, each figure glued to its unit
                  // when a raised text scale wraps it.
                  stats: routeStatsLine(route, unit),
                  trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Bookmark glyph for routes the viewer
                        // saved from someone else (not their own).
                        // Mirrors the runs-row's `isUnsynced` icon
                        // pattern — small inline glyph that flags
                        // ownership without adding a subtitle row.
                        if (!isOwned) ...[
                          Icon(
                            Icons.bookmark_outline,
                            size: 16,
                            color: theme.colorScheme.outline,
                          ),
                          const SizedBox(width: 4),
                        ],
                        // Will-sync indicator for locally-built
                        // routes that haven't been pushed to the
                        // cloud yet. Same affordance the runs list
                        // uses for `isUnsynced` (cloud_off there;
                        // cloud_upload_outlined here because the
                        // semantic is "queued to upload" rather than
                        // "couldn't be uploaded").
                        if (isUnsynced) ...[
                          Tooltip(
                            message: l10n.routesQueuedToSync,
                            child: Icon(
                              Icons.cloud_upload_outlined,
                              size: 16,
                              color: theme.colorScheme.tertiary,
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        if (isOfflinePinned) ...[
                          Tooltip(
                            message: l10n.routesSavedForOffline,
                            child: Icon(
                              Icons.download_done,
                              size: 16,
                              color: AppSemanticColors.of(context).success,
                            ),
                          ),
                          const SizedBox(width: 4),
                        ],
                        if (isOwned)
                          IconButton(
                            icon: Icon(
                              route.isStarred ? Icons.star : Icons.star_border,
                              color: route.isStarred
                                  ? AppSemanticColors.of(context).crown
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                            tooltip: route.isStarred
                                ? l10n.routesUnstarRoute
                                : l10n.routesStarForWatch,
                            onPressed: () => _toggleStar(route),
                          ),
                      ],
                    ),
                  onTap: () async {
                      if (_selecting) {
                        if (!isOwned) return;
                        _toggleSelection(route.id);
                        return;
                      }
                      await Navigator.push<void>(
                        context,
                        MaterialPageRoute<void>(
                          settings: ScreenName.routeDetail.settings,
                          builder: (_) => RouteDetailScreen(
                            route: route,
                            routeStore: widget.routeStore,
                            preferences: widget.preferences,
                            apiClient: widget.apiClient,
                            isOwner: isOwned,
                          ),
                        ),
                      );
                      // Refresh bookmarks so unbookmarks made on the
                      // detail screen flow back into the list.
                      _fetchBookmarks();
                    },
                );
              },
            );

    // The view row stays over the empty and error states too: it is the way
    // to Explore. Search and filters follow only once there is a library to
    // search.
    return HubTabBody(
      title: l10n.fitnessRunsRoutes,
      menu: _routeMenu(l10n),
      filters: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _viewBar(l10n, last: mergedRoutes.isEmpty),
          if (mergedRoutes.isNotEmpty) _filterBar(theme, l10n),
        ],
      ),
      selection: _selecting
          ? _selectionBar(visible: routes, ownedIds: ownedIds)
          : null,
      // The list never refreshed on its own: a stale cache stayed stale with
      // no way to ask again (issue #1374 FS-5).
      onRefresh: _refresh,
      banner: unplaced == 0
          ? null
          : SheetNote(
              key: const ValueKey('routes-unplaced-note'),
              icon: Icons.help_outline,
              title: l10n.routesUnplacedNotice(unplaced),
              action: TextButton(
                key: const ValueKey('routes-unplaced-review'),
                onPressed: () => showUnplacedRoutesSheet(
                  context,
                  store: widget.routeStore,
                  statsOf: (route) =>
                      routeStatsLine(route, widget.preferences.unit),
                ),
                child: Text(l10n.coachingReview),
              ),
            ),
      body: body,
    );
  }

  Future<void> _refresh() =>
      Future.wait([
        _fetchRemoteRoutes(),
        _fetchBookmarks(),
        if (_starredOnly) _ensureStarredLoaded(),
      ]);

  void _setSurface(_SurfaceFilter v) {
    setState(() {
      _surfaceFilter = v;
      _visibleCount = _kRoutesPageSize;
    });
    _persistFilters();
  }

  void _setDistance(DistanceBucket v) {
    setState(() {
      _distanceFilter = v;
      _visibleCount = _kRoutesPageSize;
    });
    _persistFilters();
  }

  void _setSort(_RouteSort v) {
    setState(() {
      _sort = v;
      _visibleCount = _kRoutesPageSize;
    });
    _persistFilters();
  }

  void _toggleStarredOnly() {
    final turningOn = !_starredOnly;
    setState(() {
      _starredOnly = turningOn;
      _visibleCount = _kRoutesPageSize;
    });
    _persistFilters();
    if (turningOn) _ensureStarredLoaded();
  }

  /// Starred, the most-toggled filter: Mine's one quick chip, which
  /// `FilterBar` draws as a toggle icon button in the search row.
  FilterToggle _starredToggle(AppLocalizations l10n) => FilterToggle(
        key: const ValueKey('routes-starred-toggle'),
        label: l10n.routesStarred,
        icon: Icons.star_border,
        selectedIcon: Icons.star,
        selectedColor: AppSemanticColors.of(context).crown,
        selected: _starredOnly,
        onChanged: (_) => _toggleStarredOnly(),
      );

  /// Search, Starred ([_starredToggle]) and Filters for surface, distance and
  /// sort, whose non-default values show as removable chips on the line
  /// under it. Mirrors the web `/routes` toolbar's set.
  FilterBar _filterBar(ThemeData theme, AppLocalizations l10n) {
    ActiveFilter active(String label, VoidCallback onRemove) => ActiveFilter(
          label: label,
          onRemove: onRemove,
          removeTooltip: l10n.filterBarRemoveFilter(label),
        );
    final filters = [
      if (_surfaceFilter != _SurfaceFilter.any)
        active(_surfaceLabel(l10n, _surfaceFilter),
            () => _setSurface(_SurfaceFilter.any)),
      if (_distanceFilter != DistanceBucket.any)
        active(distanceBucketLabel(l10n, _distanceFilter, _useMiles),
            () => _setDistance(DistanceBucket.any)),
      if (_sort != _RouteSort.newest)
        active(_sortLabel(l10n, _sort), () => _setSort(_RouteSort.newest)),
    ];
    return FilterBar(
      key: const ValueKey('routes-filter-bar'),
      search: AppSearchField(
        controller: _searchCtl,
        hint: l10n.routesSearchHint,
        clearTooltip: l10n.routesClearSearch,
        onChanged: (v) {
          setState(() {
            _search = v;
            _visibleCount = _kRoutesPageSize;
          });
          _persistFilters();
        },
      ),
      chips: [_starredToggle(l10n)],
      activeFilters: filters,
      filtersLabel: l10n.filterBarFilters,
      filtersSemanticLabel:
          filters.isEmpty ? null : l10n.filterBarFiltersCount(filters.length),
      activeFilterCount: filters.length,
      onOpenFilters: _openFilters,
    );
  }

  Future<void> _openFilters() {
    final l10n = AppLocalizations.of(context);
    return showFilterSheet(
      context: context,
      title: l10n.filterBarFilters,
      doneLabel: l10n.filterBarDone,
      builder: (sheetContext, setSheet) {
        final theme = Theme.of(sheetContext);
        Widget group<T>(String heading, List<T> values, T selected,
                String Function(T) label, ValueChanged<T> onPick) =>
            Padding(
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
                      spacing: AppSpace.sm,
                      children: [
                        for (final v in values)
                          wrappingChoiceChip(
                            label: label(v),
                            selected: v == selected,
                            onSelected: (_) {
                              onPick(v);
                              setSheet(() {});
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            group(l10n.filterBarSurface, _SurfaceFilter.values,
                _surfaceFilter, (v) => _surfaceLabel(l10n, v), _setSurface),
            group(
                l10n.filterBarDistance,
                DistanceBucket.values,
                _distanceFilter,
                (v) => distanceBucketLabel(l10n, v, _useMiles),
                _setDistance),
            group(l10n.filterBarSort, _RouteSort.values, _sort,
                (v) => _sortLabel(l10n, v), _setSort),
          ],
        );
      },
    );
  }

  /// "n of m routes" at the head of the list, the same line Runs and Plans
  /// draw, with Clear filters while any filter or search narrows the list.
  Widget _countRow(AppLocalizations l10n,
          {required int visible, required int total}) =>
      ListSummary(
        key: const ValueKey('routes-summary'),
        text: l10n.routesCountMeta(visible, total),
        action: _filtersActive()
            ? TextButton(
                onPressed: _clearFilters,
                child: Text(l10n.routesClearFilters),
              )
            : null,
      );

  /// Build and Import, behind the hub's ⋮ as every Fitness tab's actions
  /// are. Without an api client there is nothing to build against. A pull
  /// syncs the list.
  List<HubMenuItem> _routeMenu(AppLocalizations l10n) => [
        if (_show.value == RoutesShow.mine) ...[
          if (widget.apiClient != null)
            HubMenuItem(
              itemKey: const ValueKey('routes-build-action'),
              label: l10n.routesBuild,
              description: l10n.routesBuildDescription,
              icon: Icons.add_location_alt,
              onSelected: _openBuilder,
            ),
          HubMenuItem(
            itemKey: const ValueKey('routes-import-action'),
            label: l10n.routesImport,
            description: l10n.routesImportDescription,
            icon: Icons.upload_file,
            onSelected: _importFile,
          ),
        ],
      ];
}

double _shownM(cm.Route r) =>
    routeDisplayDistanceM(r.distanceMetres, r.officialDistanceMetres);

/// A route card's stats line, "26.48 mi  •  751 ft ↑", in the reader's unit.
///
/// Every space inside a figure is non-breaking, so a raised text scale wraps
/// the line between the two figures and never between a number and its unit.
@visibleForTesting
String routeStatsLine(cm.Route route, cm.DistanceUnit unit) {
  String glued(String s) => s.replaceAll(' ', '\u00A0');
  return '${glued(UnitFormat.distance(_shownM(route), unit))}'
      '  •  ${glued('${UnitFormat.elevation(route.elevationGainMetres, unit)} ↑')}';
}

String _surfaceLabel(AppLocalizations l10n, _SurfaceFilter v) => switch (v) {
      _SurfaceFilter.any => l10n.routesSurfaceAny,
      _SurfaceFilter.road => l10n.routesSurfaceRoad,
      _SurfaceFilter.trail => l10n.routesSurfaceTrail,
      _SurfaceFilter.mixed => l10n.routesSurfaceMixed,
    };


String _sortLabel(AppLocalizations l10n, _RouteSort v) => switch (v) {
      _RouteSort.newest => l10n.routesSortNewest,
      _RouteSort.longest => l10n.routesSortLongest,
      _RouteSort.shortest => l10n.routesSortShortest,
      _RouteSort.mostRun => l10n.routesSortMostRun,
      _RouteSort.az => l10n.routesSortAlpha,
    };
