import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart'
    show FilterBar;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/offline_store_wipe.dart';
import '../lib/preferences.dart';
import '../lib/screens/explore_screen.dart';
import '../lib/screens/global_segments_screen.dart';
import '../lib/screens/route_builder_screen.dart';
import '../lib/screens/routes_screen.dart';
import 'pump_until.dart';
import 'worst_case_layout.dart';

/// Signed-out fake — non-null so the api-gated discovery maps render, null
/// userId so no fetch paths fire. The Explore views' reads answer empty.
class _FakeApi extends ApiClient {
  @override
  Future<List<String>> fetchPopularRouteTags({int limit = 20}) async =>
      const [];

  @override
  Future<List<cm.GlobalSegmentSummary>> fetchGlobalSegmentSummaries() async =>
      const [];

  @override
  Future<List<cm.DiscoverableRoutePin>> fetchDiscoverableRoutesInBbox({
    required double minLng,
    required double minLat,
    required double maxLng,
    required double maxLat,
    int limit = 100,
    String filter = 'popular',
    List<double>? distMin,
    List<double?>? distMax,
  }) async =>
      const [];
}

/// Explore's map read fails until [up] is set, then answers empty.
class _MapDownApi extends _FakeApi {
  bool up = false;
  int calls = 0;

  @override
  Future<List<cm.DiscoverableRoutePin>> fetchDiscoverableRoutesInBbox({
    required double minLng,
    required double minLat,
    required double maxLng,
    required double maxLat,
    int limit = 100,
    String filter = 'popular',
    List<double>? distMin,
    List<double?>? distMax,
  }) async {
    calls++;
    if (!up) throw Exception('network');
    return const [];
  }
}

/// Signed in, owns no routes, and cannot load the routes it bookmarked.
class _BookmarksDownApi extends ApiClient {
  int bookmarkCalls = 0;

  @override
  String? get userId => 'u';

  @override
  Future<cm.KeysetPage<cm.Route>> getRoutes({
    int limit = 200,
    List<Object?>? after,
    bool starredOnly = false,
  }) async =>
      const cm.KeysetPage(<cm.Route>[], null);

  @override
  Future<List<cm.Route>> fetchBookmarkedRoutes({int limit = 200}) async {
    bookmarkCalls++;
    throw Exception('saved_routes unreachable');
  }
}

/// Signed in with nothing in the cloud: every read answers empty.
class _SignedInApi extends _FakeApi {
  @override
  String? get userId => 'u';

  @override
  Future<cm.KeysetPage<cm.Route>> getRoutes({
    int limit = 200,
    List<Object?>? after,
    bool starredOnly = false,
  }) async =>
      const cm.KeysetPage(<cm.Route>[], null);

  @override
  Future<List<cm.Route>> fetchBookmarkedRoutes({int limit = 200}) async =>
      const [];
}

class _SwitchApi extends _SignedInApi {
  String? _user = 'u';
  final _changes = StreamController<String?>.broadcast(sync: true);

  @override
  String? get userId => _user;

  @override
  Stream<String?> get authUserChanges => _changes.stream;

  void become(String? id) {
    _user = id;
    _changes.add(id);
  }
}

/// Each account has a bookmark of its own and more pages behind the first.
class _AccountListApi extends _SwitchApi {
  final List<(String?, List<Object?>?)> pages = [];
  final List<String> deleted = [];
  final Map<String, Completer<void>> gates = {};
  int bookmarkReads = 0;

  @override
  Future<cm.KeysetPage<cm.Route>> getRoutes({
    int limit = 200,
    List<Object?>? after,
    bool starredOnly = false,
  }) async {
    pages.add((userId, after));
    return cm.KeysetPage(const <cm.Route>[], ['cursor-$userId']);
  }

  @override
  Future<List<cm.Route>> fetchBookmarkedRoutes({int limit = 200}) async {
    final reader = userId;
    bookmarkReads++;
    await gates[reader]?.future;
    return [
      cm.Route(
        id: 'mark-$reader',
        userId: 'someone',
        name: 'Loop of $reader',
        waypoints: const [
          cm.Waypoint(lat: 51.5, lng: -0.12),
          cm.Waypoint(lat: 51.51, lng: -0.13),
        ],
        distanceMetres: 5000,
        elevationGainMetres: 50,
      ),
    ];
  }

  @override
  Future<void> deleteRoute(String routeId) async => deleted.add(routeId);
}

/// Each delete waits for [gate], so a sync can run while it is out.
class _DeletingApi extends _SignedInApi {
  final List<String> deleted = [];
  final gate = Completer<void>();

  @override
  Future<void> deleteRoute(String routeId) async {
    deleted.add(routeId);
    await gate.future;
  }
}

/// Shows [held] under the owner each names. [unread] get no answer.
class _HolderApi extends _DeletingApi {
  final Map<String, cm.Route> held = {};
  final Set<String> unread = {};

  @override
  Future<({cm.Route? route, String? ownerId})> fetchRouteById(
      String routeId) async {
    if (unread.contains(routeId)) throw Exception('500');
    final route = held[routeId];
    return (route: route, ownerId: route?.userId);
  }
}

/// Holds its first delete until [gate].
class _SwitchDeletingApi extends _SwitchApi {
  final List<String> deleted = [];
  final gate = Completer<void>();

  @override
  Future<void> deleteRoute(String routeId) async {
    deleted.add(routeId);
    await gate.future;
  }
}

class _StarredDownApi extends _SignedInApi {
  bool offline = true;

  @override
  Future<cm.KeysetPage<cm.Route>> getRoutes({
    int limit = 200,
    List<Object?>? after,
    bool starredOnly = false,
  }) async =>
      starredOnly && offline
          ? throw Exception('offline')
          : const cm.KeysetPage(<cm.Route>[], null);
}

class _CountingApi extends _SignedInApi {
  int reads = 0;

  @override
  Future<cm.KeysetPage<cm.Route>> getRoutes({
    int limit = 200,
    List<Object?>? after,
    bool starredOnly = false,
  }) {
    reads++;
    return super
        .getRoutes(limit: limit, after: after, starredOnly: starredOnly);
  }
}

List<cm.Route> _makeRoutes(int count) {
  return [
    for (int i = 0; i < count; i++)
      cm.Route(
        id: 'route-${i.toString().padLeft(3, '0')}',
        userId: 'test-user',
        name: 'Route $i',
        waypoints: const [
          cm.Waypoint(lat: 51.5, lng: -0.12),
          cm.Waypoint(lat: 51.51, lng: -0.13),
        ],
        distanceMetres: 5000,
        elevationGainMetres: 50,
      ),
  ];
}

/// Routes named exactly as given, so a search / sort case can name them back.
List<cm.Route> _namedRoutes(List<String> names) {
  return [
    for (int i = 0; i < names.length; i++)
      cm.Route(
        id: 'route-${i.toString().padLeft(3, '0')}',
        userId: 'test-user',
        name: names[i],
        waypoints: const [
          cm.Waypoint(lat: 51.5, lng: -0.12),
          cm.Waypoint(lat: 51.51, lng: -0.13),
        ],
        distanceMetres: 5000,
        elevationGainMetres: 50,
      ),
  ];
}

Future<Preferences> _makePrefs() async {
  SharedPreferences.setMockInitialValues({});
  final p = Preferences();
  await p.init();
  return p;
}

Future<void> _pump(WidgetTester tester,
    {required Preferences prefs,
    ApiClient? api,
    LocalRouteStore? routeStore,
    ValueNotifier<RoutesShow>? show,
    RoutesShow initialShow = RoutesShow.mine,
    double textScale = 1.0}) {
  return tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: RoutesScreen(
        apiClient: api,
        routeStore: routeStore ?? LocalRouteStore(),
        preferences: prefs,
        show: show,
        initialShow: initialShow,
      ),
    ),
  );
}

// The route list's own scroller. The chip lines above it are horizontal
// scrollers too, so "the first Scrollable" is not the list.
final _routeList = find.byElementPredicate(
  (e) =>
      e.widget is Scrollable &&
      (e.widget as Scrollable).axisDirection == AxisDirection.down &&
      !isNestedScrollOuter(e),
);

/// Picks [view]'s chip (decisions § 3162).
Future<void> _pickView(WidgetTester tester, RoutesShow view) async {
  await tester.tap(
      find.byKey(ValueKey('tab-view-${view.name}')).hitTestable().first);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  worstCaseTestWidgets('the route cards', (tester, locale) async {
    final prefs = await _makePrefs();
    // ignore: invalid_use_of_visible_for_testing_member
    final store = LocalRouteStore()
      // ignore: invalid_use_of_visible_for_testing_member
      ..debugSeed(_namedRoutes(
          ['Pocahontas State Park long loop with the lake', 'River 5k']));
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: RoutesScreen(routeStore: store, preferences: prefs),
    ));
    await tester.pump();
    // At 2x in some locales the page's heading and controls fill the first
    // screen; the walk scrolls them away and lays the cards out.
    await walkScrollable(tester, _routeList, 'Routes');
    expect(find.byType(Card), findsWidgets);
  });

  testWidgets('starred routes that were not read are not "no match"',
      (tester) async {
    final prefs = await _makePrefs();
    // ignore: invalid_use_of_visible_for_testing_member
    final store = LocalRouteStore()
      // ignore: invalid_use_of_visible_for_testing_member
      ..debugSeed(_namedRoutes(['River 5k']));
    final api = _StarredDownApi();
    await _pump(tester, prefs: prefs, api: api, routeStore: store);
    await tester.pump();
    await tester.tap(find.byTooltip('Starred'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final l10n = AppLocalizations.of(tester.element(find.byType(RoutesScreen)));
    final error = find.byKey(const ValueKey('routes-starred-error'));
    expect(error, findsOneWidget);
    expect(find.text(l10n.routesNoMatch), findsNothing);

    api.offline = false;
    await tester.tap(
        find.descendant(of: error, matching: find.text(l10n.errorStateRetry)));
    await pumpUntil(
        tester, () => find.text(l10n.routesNoMatch).evaluate().isNotEmpty,
        describe: 'the answer: none are starred');
    expect(error, findsNothing);
  });

  group('RoutesScreen — initial render', () {
    testWidgets('AppBar carries the "Routes" title', (tester) async {
      // Routes is a pushed full-screen destination (Fitness → Runs →
      // Routes), no longer a bottom-nav tab — the AppBar names it.
      final prefs = await _makePrefs();
      await _pump(tester, prefs: prefs);
      await tester.pump();
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Routes'), findsOneWidget);
    });

    testWidgets('an empty My routes offers Public routes, which opens Explore',
        (tester) async {
      final prefs = await _makePrefs();
      final show = ValueNotifier(RoutesShow.mine);
      addTearDown(show.dispose);
      await _pump(tester, prefs: prefs, api: _FakeApi(), show: show);
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('routes-empty-explore')));
      await tester.pump();
      expect(show.value, RoutesShow.routes);
      expect(find.byType(ExploreScreen), findsOneWidget);
      expect(find.byKey(const Key('hub-menu')), findsNothing,
          reason: 'Build belongs to My routes, not to Explore');
    });

    testWidgets(
        'with no api client the empty state offers Import, not Build',
        (tester) async {
      final prefs = await _makePrefs();
      await _pump(tester, prefs: prefs);
      await tester.pump();
      expect(find.widgetWithText(FilledButton, 'Import'), findsOneWidget);
      expect(
          find.text('Tap Import to add a GPX, KML, KMZ, GeoJSON, or TCX file.'),
          findsOneWidget);
      expect(find.textContaining('Tap Build'), findsNothing,
          reason: 'there is no Build without an api client');
    });

    testWidgets(
        "a failed read of Explore's map says so with Retry, not an empty map "
        '(FS-10)', (tester) async {
      final prefs = await _makePrefs();
      final api = _MapDownApi();
      await _pump(tester,
          prefs: prefs, api: api, initialShow: RoutesShow.routes);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      // The note lives in the sheet, which rises to show it (decisions
      // § 2892), never over the map.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final failed = find.byKey(const ValueKey('explore-load-failed'));
      expect(failed, findsOneWidget);
      api.up = true;
      final before = api.calls;
      final retry = find.byKey(const ValueKey('explore-retry'));
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pump();
      expect(api.calls, greaterThan(before));
      await tester.pump();
      expect(failed, findsNothing);
    });

    testWidgets(
        'Explore carries no other-map buttons: the heat maps are the Heat '
        'layer in its Filters', (tester) async {
      final prefs = await _makePrefs();
      await _pump(tester,
          prefs: prefs, api: _FakeApi(), initialShow: RoutesShow.routes);
      await tester.pump();
      expect(find.byKey(const ValueKey('routes-heatmap-link')), findsNothing);
      expect(find.byKey(const ValueKey('run-heatmap-link')), findsNothing);
      expect(find.text('Popular routes'), findsNothing);

      await tester.tap(find.byKey(const ValueKey('explore-filters')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('map-layer-heat')), findsOneWidget);
      expect(find.text('Where people run most'), findsOneWidget);
    });

    testWidgets('hides the cloud-sync icon when apiClient is null',
        (tester) async {
      // Reason: without a signed-in user the cloud_download icon must
      // not appear — there is nothing to sync.
      final prefs = await _makePrefs();
      await _pump(tester, prefs: prefs);
      await tester.pump();
      expect(find.byIcon(Icons.cloud_download), findsNothing);
    });

    testWidgets('shows the empty state when there are no routes',
        (tester) async {
      // With an api client the empty-state copy names BOTH Build (its
      // button) and Import (the ⋮) so a first-time user finds both.
      // Without one Build is absent and the copy names Import alone (the
      // no-api-client case below).
      final prefs = await _makePrefs();
      await _pump(tester, prefs: prefs, api: _FakeApi());
      await tester.pump();
      expect(find.text('No routes yet'), findsOneWidget);
      // Match the new copy.
      expect(
        find.textContaining('Tap Build to draw a route'),
        findsOneWidget,
      );
      expect(find.textContaining('Import a GPX'), findsOneWidget);
    });
  });

  group('RoutesScreen — bookmarks', () {
    testWidgets('a failed bookmark load says so instead of vanishing silently',
        (tester) async {
      final prefs = await _makePrefs();
      final api = _BookmarksDownApi();
      await _pump(tester, prefs: prefs, api: api);
      await pumpUntil(
        tester,
        () => find
            .text('Could not load your bookmarked routes')
            .evaluate()
            .isNotEmpty,
        describe: 'the bookmarks-failed banner',
      );
      expect(api.bookmarkCalls, 1);
      // Drain the banner's auto-dismiss timer.
      await tester.pump(const Duration(seconds: 7));
    });
  });

  group('RoutesScreen — per-card row polish', () {
    // Polish iteration after the original chip-pill strip — the
    // user noted the routes cards were visibly taller than the
    // History tab's run cards. Subtitle is now a single line
    // (`distance · elevation`) matching runs' `date · duration`,
    // and the state badges moved into the trailing row + a small
    // title-prefix glyph for public routes. Tests here pin the
    // new inline shape.
    testWidgets(
      'unsynced (locally-built) routes show the cloud-upload glyph '
      'in the trailing row',
      (tester) async {
        final prefs = await _makePrefs();
        // ignore: invalid_use_of_visible_for_testing_member
        final routeStore = LocalRouteStore()
          // Seed WITHOUT marking synced — these are local-only.
          // ignore: invalid_use_of_visible_for_testing_member
          ..debugSeed(_makeRoutes(1), markSynced: false);
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: RoutesScreen(
              apiClient: null,
              routeStore: routeStore,
              preferences: prefs,
            ),
          ),
        );
        await tester.pump();
        // Inline glyph + tooltip — single-line row, no subtitle bloat.
        expect(find.byIcon(Icons.cloud_upload_outlined), findsOneWidget);
        expect(find.byTooltip('Queued to sync'), findsOneWidget);
      },
    );

    testWidgets(
      'synced routes do NOT show the cloud-upload glyph',
      (tester) async {
        final prefs = await _makePrefs();
        // ignore: invalid_use_of_visible_for_testing_member
        final routeStore = LocalRouteStore()
          // debugSeed defaults to markSynced=true.
          // ignore: invalid_use_of_visible_for_testing_member
          ..debugSeed(_makeRoutes(1));
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: RoutesScreen(
              apiClient: null,
              routeStore: routeStore,
              preferences: prefs,
            ),
          ),
        );
        await tester.pump();
        expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
      },
    );

    testWidgets(
      'public routes show the globe glyph as a title prefix',
      (tester) async {
        final prefs = await _makePrefs();
        final publicRoute = cm.Route(
          id: 'public-route-1',
          userId: 'test-user',
          name: 'Open to all',
          waypoints: const [
            cm.Waypoint(lat: 51.5, lng: -0.12),
            cm.Waypoint(lat: 51.51, lng: -0.13),
          ],
          distanceMetres: 5000,
          elevationGainMetres: 50,
          isPublic: true,
        );
        // ignore: invalid_use_of_visible_for_testing_member
        final routeStore = LocalRouteStore()
          // ignore: invalid_use_of_visible_for_testing_member
          ..debugSeed([publicRoute]);
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: RoutesScreen(
              apiClient: null,
              routeStore: routeStore,
              preferences: prefs,
            ),
          ),
        );
        await tester.pump();
        expect(find.byIcon(Icons.public), findsOneWidget);
      },
    );

    testWidgets(
      'private routes do NOT show the globe glyph — keeps the '
      'title clean on the default-case route',
      (tester) async {
        final prefs = await _makePrefs();
        // ignore: invalid_use_of_visible_for_testing_member
        final routeStore = LocalRouteStore()
          // _makeRoutes defaults to isPublic=false.
          // ignore: invalid_use_of_visible_for_testing_member
          ..debugSeed(_makeRoutes(1));
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: RoutesScreen(
              apiClient: null,
              routeStore: routeStore,
              preferences: prefs,
            ),
          ),
        );
        await tester.pump();
        expect(find.byIcon(Icons.public), findsNothing);
      },
    );

    testWidgets(
      'route subtitle is a single line (distance · elevation) — '
      'matches the History tab card height',
      (tester) async {
        // Pre-fix the routes-card subtitle had a two-row Column
        // (distance line + Wrap badge chips below) which made the
        // card visibly taller than the History tab's run-card.
        // Both are now single-line.
        final prefs = await _makePrefs();
        // ignore: invalid_use_of_visible_for_testing_member
        final routeStore = LocalRouteStore()
          // ignore: invalid_use_of_visible_for_testing_member
          ..debugSeed(_makeRoutes(1));
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: RoutesScreen(
              apiClient: null,
              routeStore: routeStore,
              preferences: prefs,
            ),
          ),
        );
        await tester.pump();
        // 5 km / 50 m gain — pinned in `_makeRoutes`. Subtitle
        // text contains both pieces of metadata in the same Text.
        expect(
          find.textContaining('5.00\u00A0km'),
          findsOneWidget,
        );
        expect(
          find.textContaining('50\u00A0m\u00A0↑'),
          findsOneWidget,
        );
      },
    );
  });

  group('RoutesScreen pagination', () {
    test('shouldShowRoutesLoadMore — local rows beyond visibleCount', () {
      expect(
        // ignore: invalid_use_of_visible_for_testing_member
        shouldShowRoutesLoadMore(
          visibleCount: 20,
          totalCount: 25,
          remoteHasMore: false,
          apiSignedIn: false,
        ),
        isTrue,
      );
    });

    test('shouldShowRoutesLoadMore — exhausted local + signed-in cloud', () {
      expect(
        // ignore: invalid_use_of_visible_for_testing_member
        shouldShowRoutesLoadMore(
          visibleCount: 20,
          totalCount: 20,
          remoteHasMore: true,
          apiSignedIn: true,
        ),
        isTrue,
      );
    });

    test('shouldShowRoutesLoadMore — exhausted local + cloud says done', () {
      expect(
        // ignore: invalid_use_of_visible_for_testing_member
        shouldShowRoutesLoadMore(
          visibleCount: 20,
          totalCount: 20,
          remoteHasMore: false,
          apiSignedIn: true,
        ),
        isFalse,
      );
    });

    test('shouldShowRoutesLoadMore — signed out, no local extras', () {
      expect(
        // ignore: invalid_use_of_visible_for_testing_member
        shouldShowRoutesLoadMore(
          visibleCount: 20,
          totalCount: 20,
          remoteHasMore: true,
          apiSignedIn: false,
        ),
        isFalse,
      );
    });

    testWidgets('shows first page + Load more when 25 routes cached',
        (tester) async {
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()..debugSeed(_makeRoutes(25));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RoutesScreen(
            apiClient: null,
            routeStore: routeStore,
            preferences: prefs,
          ),
        ),
      );
      await tester.pump();

      // First page = 20 routes; remaining 5 hidden behind the footer.
      // ListView.builder is lazy; scroll to materialise the footer.
      await tester.scrollUntilVisible(
        find.text('Load 20 more'),
        300,
        scrollable: _routeList,
      );
      expect(find.text('Load 20 more'), findsOneWidget);
    });

    testWidgets('Load more hidden when fewer routes than page size',
        (tester) async {
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()..debugSeed(_makeRoutes(5));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RoutesScreen(
            apiClient: null,
            routeStore: routeStore,
            preferences: prefs,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Load 20 more'), findsNothing);
    });

    testWidgets('tapping Load more reveals the next local page',
        (tester) async {
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()..debugSeed(_makeRoutes(25));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RoutesScreen(
            apiClient: null,
            routeStore: routeStore,
            preferences: prefs,
          ),
        ),
      );
      await tester.pump();

      await tester.scrollUntilVisible(
        find.text('Load 20 more'),
        300,
        scrollable: _routeList,
      );
      expect(find.text('Load 20 more'), findsOneWidget);
      // ensureVisible — the route-cards are taller after the
      // polish round (96×56 thumbnail vs the old 72×40), so the
      // load-more footer drifted a few pixels past the 600-px test
      // viewport. ensureVisible re-anchors the scroll so the tap
      // offset lands inside the renderbox.
      await tester.ensureVisible(find.text('Load 20 more'));
      await tester.pump();
      await tester.tap(find.text('Load 20 more'));
      await tester.pump();

      // 25 ≤ 40 (next page) + apiClient null → no further button.
      expect(find.text('Load 20 more'), findsNothing);
    });
  });

  group('RoutesScreen — selection mode (bulk delete)', () {
    testWidgets('the long-press hint is shown, then yields to the app bar',
        (tester) async {
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()
        // ignore: invalid_use_of_visible_for_testing_member
        ..debugSeed(_makeRoutes(3));
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RoutesScreen(
          apiClient: null,
          routeStore: routeStore,
          preferences: prefs,
        ),
      ));
      await tester.pump();
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));

      // A long press is the only route into multi-select, so it is announced
      // while there is something to select.
      expect(find.text(l10n.routesSelectionHint), findsOneWidget);

      await tester.longPress(find.text('Route 0'));
      await tester.pump();

      // Once selecting, the app bar carries the affordances and the hint is
      // spent — leaving it would restate a mode the user is already in.
      expect(find.text(l10n.routesSelectionHint), findsNothing);
    });

    testWidgets('no long-press hint when nothing on screen is selectable',
        (tester) async {
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore();
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RoutesScreen(
          apiClient: null,
          routeStore: routeStore,
          preferences: prefs,
        ),
      ));
      await tester.pump();
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      expect(find.text(l10n.routesSelectionHint), findsNothing);
    });

    testWidgets('long-press on a route enters selection mode + shows banner',
        (tester) async {
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()
        // ignore: invalid_use_of_visible_for_testing_member
        ..debugSeed(_makeRoutes(3));
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RoutesScreen(
          apiClient: null,
          routeStore: routeStore,
          preferences: prefs,
        ),
      ));
      await tester.pump();

      // Pre-state: no selection banner.
      expect(find.textContaining(' selected'), findsNothing);

      await tester.longPress(find.text('Route 0'));
      await tester.pump();

      expect(find.text('1 selected'), findsOneWidget);
      // Banner controls — Cancel, Select all, Delete.
      expect(find.byIcon(Icons.close), findsOneWidget);
      expect(find.byIcon(Icons.select_all), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
    });

    testWidgets('tap on another route in selection mode adds to the selection',
        (tester) async {
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()
        // ignore: invalid_use_of_visible_for_testing_member
        ..debugSeed(_makeRoutes(3));
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RoutesScreen(
          apiClient: null,
          routeStore: routeStore,
          preferences: prefs,
        ),
      ));
      await tester.pump();

      await tester.longPress(find.text('Route 0'));
      await tester.pump();
      await tester.tap(find.text('Route 1'));
      await tester.pump();

      expect(find.text('2 selected'), findsOneWidget);
    });

    testWidgets('Cancel button exits selection mode', (tester) async {
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()
        // ignore: invalid_use_of_visible_for_testing_member
        ..debugSeed(_makeRoutes(2));
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RoutesScreen(
          apiClient: null,
          routeStore: routeStore,
          preferences: prefs,
        ),
      ));
      await tester.pump();

      await tester.longPress(find.text('Route 0'));
      await tester.pump();
      expect(find.text('1 selected'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();

      expect(find.textContaining(' selected'), findsNothing);
    });

    testWidgets(
        'Delete button shows a pluralised confirm dialog; Cancel keeps the rows',
        (tester) async {
      // We exercise the UI plumbing through the dialog. The actual
      // disk-write path of `routeStore.deleteMany` is covered by the
      // local_route_store_test suite; mixing the two here forces us
      // to drive the showTopBanner Timer + dialog dismiss animation
      // which the flutter_test runner can't drain cleanly with a
      // ChangeNotifier overlay + ScaffoldMessenger banner stacked on
      // top. The Cancel branch covers the UI contract; the Confirm
      // branch is exercised via the store-level deleteMany tests.
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()
        // ignore: invalid_use_of_visible_for_testing_member
        ..debugSeed(_makeRoutes(3));
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RoutesScreen(
          apiClient: null,
          routeStore: routeStore,
          preferences: prefs,
        ),
      ));
      await tester.pump();

      await tester.longPress(find.text('Route 0'));
      await tester.pump();
      await tester.tap(find.text('Route 1'));
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pump();

      // Confirm dialog title — pluralised against the selection count.
      expect(find.text('Delete 2 routes?'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Cancel keeps everything in the store and exits the dialog.
      expect(routeStore.routes, hasLength(3));
      expect(find.text('Delete 2 routes?'), findsNothing);
    });
  });

  // decisions § 3512
  group('RoutesScreen over a change of account', () {
    testWidgets('drops the last account\'s bookmarks and place in the list, '
        'and reads the next one\'s', (tester) async {
      final api = _AccountListApi();
      await _pump(tester, prefs: await _makePrefs(), api: api);
      await pumpUntil(tester, () => tester.any(find.text('Loop of u')),
          describe: 'the first account\'s bookmark');
      await tester.tap(find.text('Load 20 more'));
      await tester.pump();
      expect(api.pages.last.$1, 'u');
      expect(api.pages.last.$2, ['cursor-u']);

      api.become(null);
      await tester.pump();
      expect(find.text('Loop of u'), findsNothing);

      api.become('v');
      await pumpUntil(tester, () => tester.any(find.text('Loop of v')),
          describe: 'the next account\'s bookmark');
      expect(find.text('Loop of u'), findsNothing);
      await tester.tap(find.text('Load 20 more'));
      await tester.pump();
      expect(api.pages.last.$1, 'v');
      expect(api.pages.last.$2, ['cursor-v']);
    });

    testWidgets('an answer read for the last account is not shown to the next',
        (tester) async {
      final late = Completer<void>();
      final api = _AccountListApi()..gates['u'] = late;
      await _pump(tester, prefs: await _makePrefs(), api: api);
      await tester.pump();
      api.become('v');
      await pumpUntil(tester, () => tester.any(find.text('Loop of v')),
          describe: 'the next account\'s bookmark');
      late.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text('Loop of v'), findsOneWidget);
      expect(find.text('Loop of u'), findsNothing);
    });

    testWidgets('a token refresh of the same person changes nothing',
        (tester) async {
      final api = _AccountListApi();
      await _pump(tester, prefs: await _makePrefs(), api: api);
      await pumpUntil(tester, () => tester.any(find.text('Loop of u')),
          describe: 'the bookmark');
      final pages = api.pages.length;
      api.become('u');
      await tester.pump();
      expect(find.text('Loop of u'), findsOneWidget);
      expect(api.bookmarkReads, 1);
      expect(api.pages, hasLength(pages));
    });

    testWidgets('a delete confirmed after it deletes nothing and says so',
        (tester) async {
      final api = _AccountListApi();
      // ignore: invalid_use_of_visible_for_testing_member
      final store = LocalRouteStore()..debugSeed(_makeRoutes(2));
      await _pump(tester,
          prefs: await _makePrefs(), api: api, routeStore: store);
      await tester.pump();
      await tester.longPress(find.text('Route 0'));
      await tester.pump();
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      api.become(null);
      await tester.pump();
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('You were signed out, so nothing was deleted.'),
          findsOneWidget);
      expect(api.deleted, isEmpty);
      expect(store.routes, hasLength(2));
      expect(find.byIcon(Icons.delete_outline), findsNothing,
          reason: 'the selection went with the account');
      await tester.pump(const Duration(seconds: 7));
    });
  });

  // decisions § 3524
  group('deleting several routes over a change of account', () {
    late LocalRouteStore store;
    late _SwitchDeletingApi api;

    Future<void> confirmThree(WidgetTester tester) async {
      final prefs = await _makePrefs();
      final dir = Directory.systemTemp.createTempSync('routes_delete_');
      addTearDown(() => dir.deleteSync(recursive: true));
      store = LocalRouteStore();
      await tester.runAsync(() async {
        await store.init(overrideDirectory: dir);
        for (final r in _makeRoutes(3)) {
          await store.save(r, markSynced: true);
        }
      });
      api = _SwitchDeletingApi();
      await _pump(tester, prefs: prefs, api: api, routeStore: store);
      await tester.pump();
      await tester.longPress(find.text('Route 0'));
      await tester.pump();
      for (final name in ['Route 1', 'Route 2']) {
        await tester.tap(find.text(name));
        await tester.pump();
      }
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await pumpUntil(tester, () => api.deleted.isNotEmpty,
          describe: 'the first delete to be sent');
    }

    testWidgets('sends no more, queues the rest for who asked, and says so',
        (tester) async {
      await confirmThree(tester);
      api.become(null);
      api.become('v');
      api.gate.complete();
      const said = 'The signed-in account changed, so deleting stopped. '
          '0 deleted; 3 will be deleted when the first account signs in here '
          'again.';
      await pumpUntil(tester, () => tester.any(find.text(said)),
          describe: 'the runner to be told');

      expect(api.deleted, ['route-000']);
      expect(store.pendingRemoteDeletesForUser('u'),
          {'route-000', 'route-001', 'route-002'});
      expect(store.pendingRemoteDeletesForUser('v'), isEmpty);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('queues nothing for an account deleted meanwhile',
        (tester) async {
      await confirmThree(tester);
      await tester.runAsync(() => store.eraseOwner('u'));
      api.become(null);
      api.gate.complete();
      await tester.runAsync(pumpEventQueue);
      await tester.pump(const Duration(seconds: 7));

      expect(api.deleted, ['route-000']);
      expect(store.pendingRemoteDeletesForUser('u'), isEmpty);
    });
  });

  testWidgets('a route sent while others are being deleted is deleted there too',
      (tester) async {
    final prefs = await _makePrefs();
    final dir = Directory.systemTemp.createTempSync('routes_delete_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = LocalRouteStore();
    final all = _makeRoutes(2);
    await tester.runAsync(() async {
      await store.init(overrideDirectory: dir);
      await store.save(all[0], markSynced: true);
      await store.save(all[1]);
    });
    final api = _DeletingApi();
    await _pump(tester, prefs: prefs, api: api, routeStore: store);
    await tester.pump();
    await tester.longPress(find.text('Route 0'));
    await tester.pump();
    await tester.tap(find.text('Route 1'));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await pumpUntil(tester, () => api.deleted.isNotEmpty,
        describe: 'the delete to reach the server');
    expect(api.deleted, [all[0].id]);

    await tester.runAsync(() => store.markRouteSynced(all[1].id));
    api.gate.complete();
    await pumpUntil(tester, () => find.text('Route 1').evaluate().isEmpty,
        describe: 'the routes to go');
    await tester.pump(const Duration(seconds: 10));

    expect(store.routes, isEmpty);
    expect(store.pendingRemoteDeletesForUser('u'), {all[1].id});
  });

  testWidgets('routes that may never have been sent are not deleted under '
      'their ids', (tester) async {
    final prefs = await _makePrefs();
    final dir = Directory.systemTemp.createTempSync('routes_delete_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = LocalRouteStore();
    final route = _makeRoutes(1).single;
    await tester.runAsync(() async {
      final before = LocalRouteStore();
      await before.init(overrideDirectory: dir);
      await before.save(route);
      File('${dir.path}/synced_route_ids.json').writeAsStringSync('{');
      await store.init(overrideDirectory: dir);
    });
    final api = _DeletingApi()..gate.complete();
    await _pump(tester, prefs: prefs, api: api, routeStore: store);
    await tester.pump();
    await tester.longPress(find.text('Route 0'));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await pumpUntil(tester, () => find.text('Route 0').evaluate().isEmpty,
        describe: 'the route to go');
    await tester.pump(const Duration(seconds: 10));

    expect(api.deleted, isEmpty);
    expect(store.deletesOwnRowOnly(route.id), isTrue);
  });

  group("another member's routes, once the list of sent ones is lost "
      '(decisions § 3536)', () {
    Future<LocalRouteStore> lostList(
        WidgetTester tester, List<cm.Route> routes) async {
      final dir = Directory.systemTemp.createTempSync('routes_unplaced_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = LocalRouteStore()..currentUserIdProvider = () => 'u';
      await tester.runAsync(() async {
        final before = LocalRouteStore()..currentUserIdProvider = () => 'u';
        await before.init(overrideDirectory: dir);
        for (final route in routes) {
          await before.save(route);
        }
        File('${dir.path}/synced_route_ids.json').writeAsStringSync('{');
        await store.init(overrideDirectory: dir);
      });
      return store;
    }

    Future<void> deleteAll(WidgetTester tester, int count) async {
      await tester.longPress(find.text('Route 0'));
      await tester.pump();
      for (var i = 1; i < count; i++) {
        await tester.tap(find.text('Route $i'));
        await tester.pump();
      }
      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    }

    testWidgets('one the server holds is deleted there', (tester) async {
      final prefs = await _makePrefs();
      final all = _makeRoutes(1);
      final store = await lostList(tester, all);
      final api = _HolderApi()
        ..gate.complete()
        ..held[all[0].id] = all[0];
      await _pump(tester, prefs: prefs, api: api, routeStore: store);
      await tester.pump();
      await deleteAll(tester, 1);
      await pumpUntil(
          tester, () => find.text('1 route deleted.').evaluate().isNotEmpty,
          describe: 'the banner');
      expect(api.deleted, [all[0].id]);
      expect(store.routes, isEmpty);
      await tester.pump(const Duration(seconds: 10));
      await tester.runAsync(store.debugWritesSettled);
    });

    testWidgets('one it does not show is said to be gone from the phone only',
        (tester) async {
      final prefs = await _makePrefs();
      final all = _makeRoutes(1);
      final store = await lostList(tester, all);
      final api = _HolderApi()..gate.complete();
      await _pump(tester, prefs: prefs, api: api, routeStore: store);
      await tester.pump();
      await deleteAll(tester, 1);
      await pumpUntil(
          tester,
          () => find
              .textContaining('1 route removed from this phone only.')
              .evaluate()
              .isNotEmpty,
          describe: 'the banner');
      expect(find.textContaining('route deleted'), findsNothing);
      expect(api.deleted, isEmpty);
      expect(store.routes, isEmpty);
      await tester.pump(const Duration(seconds: 10));
      await tester.runAsync(store.debugWritesSettled);
    });

    testWidgets('one nobody could ask about stays, and is counted as failed',
        (tester) async {
      final prefs = await _makePrefs();
      final all = _makeRoutes(2);
      final store = await lostList(tester, all);
      final api = _HolderApi()
        ..gate.complete()
        ..held[all[0].id] = all[0]
        ..unread.add(all[1].id);
      await _pump(tester, prefs: prefs, api: api, routeStore: store);
      await tester.pump();
      await deleteAll(tester, 2);
      await pumpUntil(
          tester,
          () => find.textContaining('1 deleted; 1 failed').evaluate().isNotEmpty,
          describe: 'the banner');
      expect(api.deleted, [all[0].id]);
      expect(store.routes.map((r) => r.id), [all[1].id]);
      expect(store.pendingRemoteDeletesForUser('u'), isEmpty);
      await tester.pump(const Duration(seconds: 10));
      await tester.runAsync(store.debugWritesSettled);
    });

    testWidgets('a note above the list asks about one it cannot place',
        (tester) async {
      final prefs = await _makePrefs();
      final all = _makeRoutes(1);
      final store = await lostList(tester, all);
      await _pump(tester, prefs: prefs, api: _HolderApi(), routeStore: store);
      await tester.pump();
      final note = find.byKey(const ValueKey('routes-unplaced-note'));
      expect(note, findsNothing);
      store.noteUnplaced('u', [all[0].id]);
      await tester.pump();
      expect(note, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('routes-unplaced-review')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Whose routes are these?'), findsOneWidget);
      expect(find.text('Keep as mine'), findsOneWidget);
    });
  });

  // Field report (Android, 1080x2340 at ~1.3x OS text): "Routes heatmap" cut
  // off by the sync button, "Any distance" cut off at the screen edge, titles
  // truncated to eight characters, "229" and "m ↑" on separate lines, and two
  // extended FABs parked over the cards' star buttons.
  group('RoutesScreen — phone layout at raised text scale', () {
    const phone = Size(360, 780);
    const gutter = 16.0;

    void usePhone(WidgetTester tester, {double bottomInset = 0}) {
      tester.view.physicalSize = phone;
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = FakeViewPadding(bottom: bottomInset);
      tester.view.viewPadding = FakeViewPadding(bottom: bottomInset);
      addTearDown(tester.view.reset);
    }

    // No waypoints, so the card leads with an avatar rather than a track
    // preview that would ask the fake api for a clipped trace.
    List<cm.Route> plainRoutes(int count, {String prefix = 'Route'}) => [
          for (var i = 0; i < count; i++)
            cm.Route(
              id: 'plain-$i',
              userId: 'test-user',
              name: '$prefix $i',
              waypoints: const [],
              distanceMetres: 42617,
              elevationGainMetres: 229,
            ),
        ];

    void expectInsideScreen(WidgetTester tester, Finder chips, String what) {
      expect(chips, findsWidgets);
      for (var i = 0; i < chips.evaluate().length; i++) {
        final rect = tester.getRect(chips.at(i));
        expect(rect.left, greaterThanOrEqualTo(gutter - 0.01),
            reason: '$what #$i starts inside the gutter');
        expect(rect.right, lessThanOrEqualTo(phone.width - gutter + 0.01),
            reason: '$what #$i ends inside the gutter, not clipped');
      }
    }

    for (final scale in [1.3, 2.0]) {
      testWidgets('at ${scale}x Search and Filters sit on the '
          'map, on screen', (tester) async {
        usePhone(tester);
        final prefs = await _makePrefs();
        await _pump(tester,
            prefs: prefs,
            api: _FakeApi(),
            initialShow: RoutesShow.routes,
            textScale: scale);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'no overflow stripe');
        for (final key in ['explore-search', 'explore-filters']) {
          final f = find.byKey(ValueKey(key)).hitTestable().first;
          final r = tester.getRect(f);
          expect(r.left, greaterThanOrEqualTo(0), reason: key);
          expect(r.right, lessThanOrEqualTo(phone.width), reason: key);
          expect(r.height, greaterThanOrEqualTo(kMinInteractiveDimension),
              reason: '$key keeps a 48 dp target');
        }
      });

      testWidgets('at ${scale}x Starred and Filters sit in the search row, '
          'under the view chips',
          (tester) async {
        usePhone(tester);
        final prefs = await _makePrefs();
        // ignore: invalid_use_of_visible_for_testing_member
        final store = LocalRouteStore()..debugSeed(plainRoutes(3));
        await _pump(tester, prefs: prefs, routeStore: store, textScale: scale);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'no overflow stripe');

        // Starred is a filter, so it is a toggle in the search row beside
        // Filters, never at the end of the view row (the owner's screenshot:
        // "Starred" pushed to the far right of Mine · Explore).
        final filters = find.descendant(
            of: find.byKey(const ValueKey('routes-filter-bar')),
            matching: find.byKey(const Key('filter-bar-filters')));
        final starred = find.descendant(
            of: find.byKey(const ValueKey('routes-filter-bar')),
            matching: find.byKey(const Key('filter-bar-toggle')));
        expect(starred, findsOneWidget);
        expect(
            find.descendant(
                of: find.byKey(const ValueKey('routes-view-bar')),
                matching: find.byTooltip('Starred')),
            findsNothing);
        expect(
            find.descendant(
                of: find.byKey(const ValueKey('routes-filter-bar')),
                matching: find.byKey(const Key('filter-bar-chips'))),
            findsNothing,
            reason: 'no chip line is left holding Starred alone');
        expect(tester.getCenter(starred).dy,
            closeTo(tester.getCenter(find.byType(TextField)).dy, 1),
            reason: 'Starred shares the search row');
        expect(
            tester.getRect(starred).top,
            greaterThanOrEqualTo(tester
                .getRect(find.byKey(const ValueKey('routes-view-bar')))
                .bottom));
        expectInsideScreen(tester, filters, 'Filters');
        expectInsideScreen(tester, starred, 'Starred');
        for (final control in [starred, filters]) {
          expect(tester.getSize(control).height,
              greaterThanOrEqualTo(kMinInteractiveDimension),
              reason: 'each control keeps a 48 dp tap target');
        }
      });

      testWidgets(
          'at ${scale}x the last route scrolls clear of the '
          'navigation bar', (tester) async {
        const navBar = 48.0;
        usePhone(tester, bottomInset: navBar);
        final prefs = await _makePrefs();
        // ignore: invalid_use_of_visible_for_testing_member
        final store = LocalRouteStore()..debugSeed(plainRoutes(12));
        await _pump(tester,
            prefs: prefs, api: _FakeApi(), routeStore: store, textScale: scale);
        await tester.pump();

        // A builder list only estimates its extent until the tail is laid
        // out, so jump to the end until the end stops moving.
        final list = tester.state<ScrollableState>(_routeList).position;
        for (var i = 0; i < 10 && list.pixels != list.maxScrollExtent; i++) {
          list.jumpTo(list.maxScrollExtent);
          await tester.pump();
        }
        expect(list.pixels, list.maxScrollExtent);
        final last = find.byType(Card).last;
        final lastBottom = tester.getRect(last).bottom;
        expect(find.byType(FloatingActionButton), findsNothing);
        expect(lastBottom, lessThanOrEqualTo(phone.height - navBar));
      });
    }

    testWidgets('at 1.3x a route title gets two lines, not one',
        (tester) async {
      usePhone(tester);
      final prefs = await _makePrefs();
      // The test font is Ahem, a square per glyph, so this is about the width
        // the field report saw: eight characters a line at 1.3x.
        const name = 'Pocahontas St';
      // ignore: invalid_use_of_visible_for_testing_member
      final store = LocalRouteStore()
        // ignore: invalid_use_of_visible_for_testing_member
        ..debugSeed([
          cm.Route(
            id: 'long',
            userId: 'test-user',
            name: name,
            waypoints: const [],
            distanceMetres: 42617,
            elevationGainMetres: 229,
          ),
        ]);
      await _pump(tester, prefs: prefs, routeStore: store, textScale: 1.3);
      await tester.pump();
      expect(tester.takeException(), isNull);
      final title = tester.renderObject<RenderParagraph>(find.text(name));
      expect(title.didExceedMaxLines, isFalse,
          reason: 'a 13-character name fits on two lines at 1.3x');
      expect(find.byIcon(Icons.chevron_right), findsNothing,
          reason: 'the whole card is the tap target; the chevron only cost '
              'the title width');
    });

    // decisions § 2611: Mine stays a list, on the roomier card Explore's
    // list draws, so a long name is never cut and Official is a line of its
    // own under it.
    testWidgets('at 1.3x a long route name is whole, with Official under it',
        (tester) async {
      usePhone(tester);
      final prefs = await _makePrefs();
      const name = 'Cherry Creek Trail out-and-back to Confluence Park and the '
          'long way home';
      // ignore: invalid_use_of_visible_for_testing_member
      final store = LocalRouteStore()
        // ignore: invalid_use_of_visible_for_testing_member
        ..debugSeed([
          cm.Route(
            id: 'long',
            userId: 'test-user',
            name: name,
            waypoints: const [],
            distanceMetres: 42617,
            elevationGainMetres: 229,
            official: true,
          ),
        ]);
      await _pump(tester, prefs: prefs, routeStore: store, textScale: 1.3);
      await tester.pump();
      expect(tester.takeException(), isNull);
      final title = tester.renderObject<RenderParagraph>(find.text(name));
      expect(title.didExceedMaxLines, isFalse, reason: 'the name is whole');
      final official =
          find.textContaining('Official course', findRichText: true);
      expect(official, findsOneWidget);
      expect(tester.getRect(official).top,
          greaterThanOrEqualTo(tester.getRect(find.text(name)).bottom));
    });

    testWidgets('Build in the ⋮ opens the builder over a list of routes',
        (tester) async {
      usePhone(tester);
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final store = LocalRouteStore()..debugSeed(plainRoutes(1));
      await _pump(tester, prefs: prefs, api: _FakeApi(), routeStore: store);
      await tester.pump();
      await tester.tap(find.byKey(const Key('hub-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('routes-build-action')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(RouteBuilderScreen), findsOneWidget);
    });

    testWidgets('Build and Import are both in the ⋮, with no FAB',
        (tester) async {
      usePhone(tester);
      final prefs = await _makePrefs();
      await _pump(tester, prefs: prefs, api: _FakeApi(), textScale: 1.3);
      await tester.pump();
      expect(find.byType(FloatingActionButton), findsNothing);
      await tester.tap(find.byKey(const Key('hub-menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('routes-build-action')), findsOneWidget);
      expect(find.text('Draw a route on the map'), findsOneWidget);
      expect(find.byKey(const ValueKey('routes-import-action')), findsOneWidget);
    });

    testWidgets('pulling down on an empty library syncs it', (tester) async {
      usePhone(tester);
      final api = _CountingApi();
      await _pump(tester, prefs: await _makePrefs(), api: api);
      await pumpUntil(
          tester, () => find.text('No routes yet').evaluate().isNotEmpty,
          describe: 'the first sync settles');
      final before = api.reads;
      await tester.fling(find.text('No routes yet'), const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(api.reads, before + 1);
      await tester.pumpAndSettle();
    });

    // Import is taken now and then, so it is behind the ⋮ as on Runs and
    // Races; a pull syncs, so there is no Sync button (decisions § 3001).
    for (final scale in [1.0, 2.0]) {
      testWidgets(
          'at ${scale}x with no routes, Import is in the menu and Build is the '
          'empty state\'s button', (tester) async {
        usePhone(tester);
        final prefs = await _makePrefs();
        await _pump(tester,
            prefs: prefs, api: _SignedInApi(), textScale: scale);
        await pumpUntil(
            tester, () => find.text('No routes yet').evaluate().isNotEmpty,
            describe: 'the first sync settles');
        expect(tester.takeException(), isNull, reason: 'no overflow stripe');

        expect(find.byType(FilterBar), findsOneWidget,
            reason: 'the view row alone, with nothing to filter');
        expect(find.byIcon(Icons.cloud_download), findsNothing);
        expect(find.byType(FloatingActionButton), findsNothing);
        expect(find.widgetWithText(FilledButton, 'Build'), findsOneWidget);
        expect(find.byKey(const ValueKey('routes-empty-explore')),
            findsOneWidget);

        expect(find.byKey(const ValueKey('routes-import-action')),
            findsNothing);
        await tester.tap(find.byKey(const Key('hub-menu')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('routes-import-action')),
            findsOneWidget);
        expect(find.text('Import'), findsOneWidget);
      });

      testWidgets(
          'at ${scale}x with routes, search, Starred and Filters keep their '
          'row', (tester) async {
        usePhone(tester);
        final prefs = await _makePrefs();
        // ignore: invalid_use_of_visible_for_testing_member
        final store = LocalRouteStore()..debugSeed(plainRoutes(3));
        await _pump(tester,
            prefs: prefs,
            api: _SignedInApi(),
            routeStore: store,
            textScale: scale);
        await tester.pump();
        expect(tester.takeException(), isNull, reason: 'no overflow stripe');

        final filterBar = find.byKey(const ValueKey('routes-filter-bar'));

        final field = find.descendant(
            of: filterBar, matching: find.byType(TextField));
        final starred = find.descendant(
            of: filterBar, matching: find.byKey(const Key('filter-bar-toggle')));
        final filters = find.descendant(
            of: filterBar, matching: find.byKey(const Key('filter-bar-filters')));
        expect(field, findsOneWidget);
        for (final control in [starred, filters]) {
          expect(tester.getCenter(control).dy,
              closeTo(tester.getCenter(field).dy, 1),
              reason: 'search, Starred and Filters share one row');
        }
        expect(tester.getRect(field).top,
            greaterThanOrEqualTo(tester
                .getRect(find.byKey(const ValueKey('routes-view-bar')))
                .bottom),
            reason: 'the search row is under the view row');
        expect(tester.getRect(starred).left,
            greaterThanOrEqualTo(tester.getRect(field).right));
        expectInsideScreen(tester, filters, 'Filters');
        expectInsideScreen(tester, starred, 'Starred');
      });
    }
  });

  // Owner decision 1 on issue #1374: Routes is My routes · Explore, and the
  // segment catalogue is Explore's Segments chip rather than a Fitness tab.
  group('RoutesScreen — My routes · Explore', () {
    testWidgets('the chips switch between My routes, Explore and Segments',
        (tester) async {
      final prefs = await _makePrefs();
      final show = ValueNotifier(RoutesShow.mine);
      addTearDown(show.dispose);
      await _pump(tester, prefs: prefs, api: _FakeApi(), show: show);
      await tester.pump();
      expect(find.byKey(const Key('hub-menu')), findsOneWidget);
      expect(find.byType(GlobalSegmentsScreen), findsNothing,
          reason: 'Explore is built the first time it is shown');

      await _pickView(tester, RoutesShow.routes);
      expect(show.value, RoutesShow.routes);
      expect(find.byType(ExploreScreen), findsOneWidget);

      await _pickView(tester, RoutesShow.segments);
      expect(show.value, RoutesShow.segments);
      expect(find.byType(GlobalSegmentsScreen), findsOneWidget);
      expect(find.byType(ExploreScreen), findsNothing,
          reason: 'one Explore view on screen at a time');

      await _pickView(tester, RoutesShow.mine);
      expect(show.value, RoutesShow.mine);
      expect(find.widgetWithText(FilledButton, 'Build'), findsOneWidget);
    });

    // Each view is its own body in an IndexedStack (decisions § 2490), so a
    // round trip through Explore must not reset what the runner typed or
    // chose in a view they left.
    testWidgets('Mine to Explore to Segments and back keeps Mine\'s search '
        'text and filters', (tester) async {
      final prefs = await _makePrefs();
      final show = ValueNotifier(RoutesShow.mine);
      addTearDown(show.dispose);
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()
        ..debugSeed(_namedRoutes(['Zürich Lakeside', 'Riverside Way']));
      await _pump(tester,
          prefs: prefs, api: _FakeApi(), routeStore: routeStore, show: show);
      await tester.pump();

      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('A–Z').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'zurich');
      await tester.pump();
      expect(find.byTooltip('Remove filter: A–Z'), findsOneWidget);
      expect(find.text('Riverside Way'), findsNothing);

      await _pickView(tester, RoutesShow.routes);
      expect(show.value, RoutesShow.routes);
      await _pickView(tester, RoutesShow.segments);
      expect(show.value, RoutesShow.segments);

      await _pickView(tester, RoutesShow.mine);
      await tester.pump(const Duration(seconds: 1));
      expect(show.value, RoutesShow.mine);
      expect(
          tester.widget<TextField>(find.byType(TextField).first).controller!.text,
          'zurich');
      expect(find.byTooltip('Remove filter: A–Z'), findsOneWidget,
          reason: 'Mine\'s filters survive the round trip');
      expect(find.text('Zürich Lakeside'), findsOneWidget);
      expect(find.text('Riverside Way'), findsNothing);
    });

    testWidgets('the search goes with the account, and a sign-in keeps one',
        (tester) async {
      final prefs = await _makePrefs();
      final api = _SwitchApi();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()
        ..debugSeed(_namedRoutes(['Zürich Lakeside', 'Riverside Way']));
      await _pump(tester, prefs: prefs, api: api, routeStore: routeStore);
      await tester.pump();
      String shown() => tester
          .widget<TextField>(find.byType(TextField).first)
          .controller!
          .text;

      await tester.enterText(find.byType(TextField).first, 'zurich');
      await tester.pump(const Duration(seconds: 1));
      final stored = await SharedPreferences.getInstance();
      expect(stored.getString(kRoutesFiltersKey), contains('zurich'));
      await wipeListFilters();

      api.become(null);
      await tester.pump(const Duration(seconds: 1));
      expect(shown(), isEmpty);
      expect(find.text('Riverside Way'), findsOneWidget);
      expect(stored.getString(kRoutesFiltersKey), isNull,
          reason: 'clearing the screen does not write the key back');

      await tester.enterText(find.byType(TextField).first, 'river');
      await tester.pump(const Duration(seconds: 1));
      api.become('v');
      await tester.pump(const Duration(seconds: 1));
      expect(shown(), 'river');
    });

    testWidgets('a host notifier opens Explore on Segments with nothing pushed',
        (tester) async {
      final prefs = await _makePrefs();
      final show = ValueNotifier(RoutesShow.mine);
      addTearDown(show.dispose);
      await _pump(tester, prefs: prefs, api: _FakeApi(), show: show);
      await tester.pump();
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      show.value = RoutesShow.segments;
      await tester.pump();
      expect(find.byType(GlobalSegmentsScreen), findsOneWidget);
      expect(navigator.canPop(), isFalse, reason: 'selected, not pushed');
    });
  });

  group('routeStatsLine', () {
    final route = cm.Route(
      id: 'r',
      userId: 'u',
      name: 'n',
      waypoints: const [],
      distanceMetres: 42617,
      elevationGainMetres: 229,
    );

    test('never leaves a breaking space between a figure and its unit', () {
      for (final unit in cm.DistanceUnit.values) {
        final pieces = routeStatsLine(route, unit).split('  •  ');
        expect(pieces, hasLength(2));
        for (final p in pieces) {
          expect(p.contains(' '), isFalse, reason: '"$p" could wrap mid-figure');
        }
      }
    });

    test('a route\'s official distance replaces the traced one', () {
      final raced = cm.Route(
        id: 'r',
        userId: 'u',
        name: 'n',
        waypoints: const [],
        distanceMetres: 42617,
        elevationGainMetres: 229,
        officialDistanceMetres: 42200,
      );
      expect(routeStatsLine(raced, cm.DistanceUnit.km).split('  •  ').first,
          '42.20\u00A0km');
    });

    test('reads elevation in the reader unit', () {
      expect(routeStatsLine(route, cm.DistanceUnit.km),
          '42.62 km  •  229 m ↑');
      expect(routeStatsLine(route, cm.DistanceUnit.mi),
          '26.48 mi  •  751 ft ↑');
    });
  });

  group('RoutesScreen — OS text scaling (issue #666 V12)', () {
    testWidgets(
        'the control rail takes its height from its controls, not a literal '
        '40 px lane', (tester) async {
      final prefs = await _makePrefs();
      // The filter header is the first row of the populated list — the
      // zero-routes empty state renders instead of it.
      // ignore: invalid_use_of_visible_for_testing_member
      final store = LocalRouteStore()..debugSeed(_makeRoutes(1));

      await _pump(tester, prefs: prefs, routeStore: store);
      await tester.pump();
      final chip = find.byKey(const ValueKey('routes-view-bar'));
      final small = tester.getSize(chip).height;
      // A 48 dp tap target; the old 40 px lane squeezed it.
      expect(small, greaterThanOrEqualTo(48));

      await _pump(tester, prefs: prefs, routeStore: store, textScale: 2.0);
      await tester.pump();
      // Pre-fix the chip measured exactly 40.0 here while needing 58, so its
      // label was cropped inside the rail.
      expect(tester.getSize(chip).height, greaterThan(small));
    });
  });

  // ── Search + sort fold (decisions § 1337) ─────────────────────────────
  //
  // Both used to run through `toLowerCase()`, whose answer differs between
  // this runtime and a browser's at 466 code points, and the `az` sort
  // additionally compared code units where web collated — two orderings that
  // disagree about 31.75 % of all pairs of Unicode letters. Both now go
  // through `catalogue_browse`'s generated fold, so the phone and the web
  // answer the same question the same way.
  group('RoutesScreen — search and sort fold', () {
    testWidgets('typing an unaccented query finds the accented route',
        (tester) async {
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()
        ..debugSeed(_namedRoutes(['İstanbul Loop', 'Riverside Way']));
      await _pump(tester, prefs: prefs, routeStore: routeStore);
      await tester.pump();

      await tester.enterText(find.byType(TextField).first, 'istanbul');
      await tester.pump();

      // A browser's `toLowerCase` renders İ as i + a combining dot, so
      // `istanbul` did NOT match there while it did here. Folding makes the
      // two agree — and the assertion holds on either runtime.
      expect(find.text('İstanbul Loop'), findsOneWidget);
      expect(find.text('Riverside Way'), findsNothing);
    });

    testWidgets('the query folds accents, so zurich reaches Zürich',
        (tester) async {
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()
        ..debugSeed(_namedRoutes(['Zürich Lakeside', 'Riverside Way']));
      await _pump(tester, prefs: prefs, routeStore: routeStore);
      await tester.pump();

      await tester.enterText(find.byType(TextField).first, 'zurich');
      await tester.pump();

      expect(find.text('Zürich Lakeside'), findsOneWidget);
      expect(find.text('Riverside Way'), findsNothing);
    });

    testWidgets('A–Z orders on the folded name, not on raw code units',
        (tester) async {
      final prefs = await _makePrefs();
      // ignore: invalid_use_of_visible_for_testing_member
      final routeStore = LocalRouteStore()
        ..debugSeed(_namedRoutes(
            ['Zaragoza Loop', 'Åre Trail', 'Riverside Way']));
      await _pump(tester, prefs: prefs, routeStore: routeStore);
      await tester.pump();

      // Sort lives in the Filters sheet.
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('A–Z').last);
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      double y(String name) => tester.getTopLeft(find.text(name)).dy;
      // Folded: "are trail" < "riverside way" < "zaragoza loop". A raw
      // code-unit order would put Å (U+00C5) after Z (U+005A) and end the
      // list with Åre — which is what this side used to do.
      expect(y('Åre Trail'), lessThan(y('Riverside Way')));
      expect(y('Riverside Way'), lessThan(y('Zaragoza Loop')));
    });
  });

}
