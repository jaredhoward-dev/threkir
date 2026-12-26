import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppInsets, AppTheme, MapControlSeat, MapRoundButton;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/main.dart' show pendingStartRunWithRoute;
import '../lib/run_stop_dock.dart' show RunStartRequest;
import '../lib/screens/public_route_screen.dart';
import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/loading_skeletons.dart';
import '../lib/widgets/pinned_action_bar.dart';
import '../lib/widgets/section_scroll_view.dart';
import 'pump_until.dart';
import 'screen_rules.dart';
import 'shell_harness.dart';
import 'supabase_test_init.dart';
import 'worst_case_layout.dart';

bool _supabaseReady = false;

Future<void> _ensureSupabase() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  await initializeTestSupabase();
  _supabaseReady = true;
}

Future<void> _pump(WidgetTester tester) {
  return tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: PublicRouteScreen(api: ApiClient(), routeId: 'fake-route-id'),
    ),
  );
}

void main() {
  setUpAll(_ensureSupabase);

  worstCaseTestWidgets('Public route', (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: PublicRouteScreen(
        api: _OwnerApi(
          name: 'Philadelphia Marathon full course, Art Museum to Manayunk '
              'and back',
        ),
        routeId: 'r1',
      ),
    ));
    await pumpUntil(
        tester, () => find.byType(MapDetailSkeleton).evaluate().isEmpty,
        describe: 'the route to load');
    await walkScrollable(tester, primaryScrollable(), 'Public route');
    await _drain(tester);
  }, layoutOnly: true);

  group('publicRouteStartTarget', () {
    test('starts against the clipped waypoints, not the source trace', () {
      final source = cm.Route(
        id: 'r1',
        userId: 'owner',
        name: 'River Loop',
        // The source route would carry the owner's full (unclipped) trace.
        waypoints: [
          cm.Waypoint(lat: 0, lng: 0),
          cm.Waypoint(lat: 0, lng: 0.001),
          cm.Waypoint(lat: 0, lng: 0.002),
          cm.Waypoint(lat: 0, lng: 0.003),
          cm.Waypoint(lat: 0, lng: 0.004),
        ],
        distanceMetres: 5000,
        elevationGainMetres: 40,
        isPublic: true,
      );
      // What the non-owner viewer is allowed to see (privacy-clipped).
      final clipped = [
        cm.Waypoint(lat: 0, lng: 0.001),
        cm.Waypoint(lat: 0, lng: 0.002),
        cm.Waypoint(lat: 0, lng: 0.003),
      ];
      final target = publicRouteStartTarget(source, clipped);
      expect(target.waypoints, clipped);
      expect(target.waypoints.length, 3);
      expect(target.id, 'r1');
      expect(target.name, 'River Loop');
      expect(target.distanceMetres, 5000);
      expect(target.isPublic, isTrue);
    });
  });

  group('PublicRouteScreen — initial render', () {
    testWidgets('renders the Route fallback title before the route loads',
        (tester) async {
      // Reason: until _route fills in, the title falls back to the
      // literal string "Route".
      await _pump(tester);
      expect(find.text('Route'), findsOneWidget);
    });

    testWidgets('first frame shows the full-body loader', (tester) async {
      await _pump(tester);
      expect(find.byType(MapDetailSkeleton), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
    });
  });

  testWidgets('the elevation stat reads in the reader\'s unit',
      (tester) async {
    SharedPreferences.setMockInitialValues({'use_miles': true});
    final prefs = Preferences();
    await prefs.init();
    registerActivePreferences(prefs);
    addTearDown(() async {
      SharedPreferences.setMockInitialValues({});
      final km = Preferences();
      await km.init();
      registerActivePreferences(km);
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: PublicRouteScreen(api: _OwnerApi(), routeId: 'r1'),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('751'), findsOneWidget);
    expect(find.text('ft'), findsOneWidget);
    expect(find.text('229'), findsNothing);
    // Drain the screen's request timeouts.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });

  group('PublicRouteScreen — matches route detail', () {
    testWidgets('a long name is shown in full under the map, and the bar '
        'repeats it only once that heading scrolls away', (tester) async {
      const name = 'Philadelphia Marathon full course, Art Museum to '
          'Manayunk and back';
      await _pumpLoaded(tester, _OwnerApi(name: name),
          size: const Size(360, 780));
      // The bar named the page while it loaded; the heading's arrival hides
      // it on the next frame.
      await tester.pump();

      final inBody = find.descendant(
          of: find.byType(SectionScrollView), matching: find.text(name));
      final inBar =
          find.descendant(of: find.byType(AppBar), matching: find.text(name));
      expect(inBody, findsOneWidget);
      expect(tester.renderObject<RenderParagraph>(inBody).didExceedMaxLines,
          isFalse,
          reason: 'the body heading wraps rather than truncating');
      double barOpacity() => tester
          .widget<AnimatedOpacity>(find.ancestor(
              of: inBar, matching: find.byType(AnimatedOpacity)))
          .opacity;
      expect(barOpacity(), 0,
          reason: 'no second, truncated copy while the heading is on screen');

      // Scrolled directly: a drag over the map would pan the map instead.
      tester
          .state<ScrollableState>(find
              .descendant(
                  of: find.byType(SectionScrollView), matching: find.byType(Scrollable))
              .first)
          .position
          .jumpTo(700);
      await pumpUntil(tester, () => barOpacity() == 1,
          describe: 'the bar to name the route once its heading is gone');
      await _drain(tester);
    });

    testWidgets('the headline figures are ones a runner uses, not a count of '
        'the line\'s points', (tester) async {
      await _pumpLoaded(tester, _OwnerApi());
      expect(find.text('Distance'), findsOneWidget);
      expect(find.text('Waypoints'), findsNothing);
      await _drain(tester);
    });

    testWidgets('Start run above the shell lands on the recorder with the '
        'route selected, asks for the start and leaves nothing over the shell',
        (tester) async {
      final routes = captureRouteRequests();
      final starts = captureStartRequests();
      await pumpShell(tester, await makeShellStores());
      await pushOverShell(tester, PublicRouteScreen(api: _OwnerApi(), routeId: 'r1'));
      await pumpUntil(
          tester, () => find.byType(MapDetailSkeleton).evaluate().isEmpty,
          describe: 'the route to load');
      await tester.tap(find.byKey(const Key('public-route-start-run')));
      await settleShell(tester);
      expect(find.byType(PublicRouteScreen), findsNothing);
      expect(shellNavigator(tester).canPop(), isFalse);
      expect(shellPage(tester), shellRunPage);
      expect(routes, ['r1']);
      expect(pendingStartRunWithRoute.value, isNull);
      expect(starts, [RunStartRequest.start]);
      await _drain(tester);
    });

    testWidgets('Start run wears the theme\'s start colour, not success green',
        (tester) async {
      await _pumpLoaded(tester, _OwnerApi());
      final start = tester.widget<FilledButton>(
          find.byKey(const Key('public-route-start-run')));
      expect(start.style, isNull,
          reason: 'the filled-button theme (Home\'s Start) supplies the '
              'colour');
      await _drain(tester);
    });

    testWidgets('the map\'s stack takes the one seat and Start run is pinned '
        'above the navigation bar, not floating', (tester) async {
      await _pumpLoaded(tester, _OwnerApi(),
          size: const Size(400, 800),
          inset: const FakeViewPadding(top: 24, bottom: 48));
      final map = tester.getRect(find.byType(LiveRunMap));
      final zoomOut = tester
          .getRect(find.byKey(const ValueKey('live-run-map-zoom-out')));
      final foot = LiveRunMap.controlStackBase(
          tester.element(find.byType(LiveRunMap)), map.width);
      expect(map.right - zoomOut.right, closeTo(MapControlSeat.end, 0.5));
      expect(foot, greaterThanOrEqualTo(MapControlSeat.gap));
      expect(map.bottom - zoomOut.bottom, closeTo(foot, 0.5));
      final start =
          tester.getRect(find.byKey(const Key('public-route-start-run')));
      expect(start.bottom, lessThanOrEqualTo(800 - 48));
      expect(start.left, closeTo(AppInsets.gutter, 0.5));
      expect(400 - start.right, closeTo(AppInsets.gutter, 0.5));
      expect(tester.getRect(find.byType(PinnedActionBar)).bottom, 800);
      expect(start.top, greaterThanOrEqualTo(map.bottom),
          reason: 'nothing of the page floats over its map');
      expect(find.byType(FloatingActionButton), findsNothing);
      await _drain(tester);
    });

    testWidgets('no page action floats over the map, and Start run stays the '
        'one filled button with the conditions composer open', (tester) async {
      await _pumpLoaded(tester, _OwnerApi(), theme: AppTheme.light);
      expect(pageControlsOver(tester, find.byType(LiveRunMap)), isEmpty);
      expect(
          controlsOnMapBesidesTheStack(tester, find.byType(LiveRunMap)), isEmpty,
          reason: 'only the round stack stands on the map');
      expect(
          find.descendant(
              of: find.byType(LiveRunMap),
              matching: find.byType(MapRoundButton)),
          findsWidgets);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(filledPrimaries(tester).map((b) => b.key),
          [const Key('public-route-start-run')]);

      await tester.tap(find.text('Report condition'));
      await tester.pump();
      expect(
          find.ancestor(
              of: find.text('Report condition'),
              matching: find.byWidgetPredicate((w) => w is FilledButton)),
          findsOneWidget,
          reason: 'the composer is open');
      expect(filledPrimaries(tester).map((b) => b.key),
          [const Key('public-route-start-run')]);
      await _drain(tester);
    });

    testWidgets('Save is an action in the app bar', (tester) async {
      await _pumpLoaded(tester, _ViewerApi());
      await tester.pump();
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      expect(
          find.descendant(
              of: find.byType(AppBar),
              matching: find.byTooltip(l10n.routeDetailBookmarkRoute)),
          findsOneWidget);
      await _drain(tester);
    });
  });
}

Future<void> _pumpLoaded(WidgetTester tester, _OwnerApi api,
    {Size size = const Size(800, 3000),
    FakeViewPadding? inset,
    ThemeData? theme}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  if (inset != null) {
    tester.view.padding = inset;
    tester.view.viewPadding = inset;
  }
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: PublicRouteScreen(api: api, routeId: 'r1'),
    ),
  );
  await pumpUntil(
      tester, () => find.byType(MapDetailSkeleton).evaluate().isEmpty,
      describe: 'the route to load');
}

// Drain the screen's request timeouts.
Future<void> _drain(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 30));
}

class _OwnerApi extends ApiClient {
  _OwnerApi({
    this.name = 'Hill Loop',
  });

  final String name;
  final List<cm.Waypoint> waypoints = const [
    cm.Waypoint(lat: 0, lng: 0),
    cm.Waypoint(lat: 0, lng: 0.01),
  ];

  @override
  String? get userId => 'owner';

  @override
  Future<({cm.Route? route, String? ownerId})> fetchRouteById(
    String routeId,
  ) async =>
      (
        route: cm.Route(
          id: routeId,
          userId: 'owner',
          name: name,
          waypoints: waypoints,
          distanceMetres: 5000,
          elevationGainMetres: 229,
        ),
        ownerId: 'owner',
      );
}

class _ViewerApi extends _OwnerApi {
  @override
  String? get userId => 'viewer';

  @override
  Future<bool> isRouteBookmarked(String routeId) async => false;
}
