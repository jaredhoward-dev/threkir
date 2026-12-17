import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/main.dart' show pendingStartRunWithRoute;
import '../lib/preferences.dart';
import '../lib/screens/route_detail_screen.dart';
import '../lib/widgets/live_run_map.dart';
import '../lib/widgets/route_arrows_layer.dart';
import '../lib/widgets/section_scroll_view.dart';
import 'worst_case_layout.dart';

/// About 1.1 km north, climbing 30 m.
const _line = [
  cm.Waypoint(lat: 10, lng: 20, elevationMetres: 10),
  cm.Waypoint(lat: 10.005, lng: 20, elevationMetres: 25),
  cm.Waypoint(lat: 10.01, lng: 20, elevationMetres: 40),
];

cm.Route _route({
  List<cm.Waypoint> line = _line,
  bool official = false,
  String userId = 'owner',
}) =>
    cm.Route(
      id: 'r1',
      userId: userId,
      name: 'Ridge',
      waypoints: line,
      distanceMetres: 1112,
      elevationGainMetres: 35,
      official: official,
    );

class _Api extends ApiClient {
  _Api({this.parkCourse = false, this.uid = 'owner'});
  final bool parkCourse;
  final String uid;

  @override
  String? get userId => uid;
  @override
  Future<Set<String>> fetchParkCourseRouteIds(List<String> routeIds) async =>
      parkCourse ? {'r1'} : {};
  @override
  Future<List<cm.Waypoint>> clipRouteForViewer(String routeId) async => _line;
  @override
  Future<List<cm.RouteMarkerRow>> fetchRouteMarkers(String routeId) async => [
        cm.RouteMarkerRow(
          id: 'm1',
          routeId: 'r1',
          userId: 'owner',
          kind: 'cutoff',
          label: 'Gate',
          lat: 10.001,
          lng: 20,
          positionM: 111.2,
          meta: const {'cutoff_elapsed_s': 3600},
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
        ),
      ];
}

Future<void> _pump(
  WidgetTester tester, {
  cm.Route? route,
  ApiClient? api,
  bool isOwner = true,
  LocalRouteStore? store,
  Locale? locale,
}) async {
  SharedPreferences.setMockInitialValues({'use_miles': false});
  final prefs = Preferences();
  await prefs.init();
  final screen = RouteDetailScreen(
    route: route ?? _route(),
    routeStore: store ?? LocalRouteStore(),
    preferences: prefs,
    apiClient: api ?? _Api(),
    isOwner: isOwner,
  );
  await tester.pumpWidget(locale != null
      ? worstCaseApp(locale: locale, home: screen)
      : MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: screen,
        ));
  // The map's pulse never settles.
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

final _switch = find.byKey(const Key('route-reverse'));

/// A screen tall enough to build the whole page at once.
void _tallPhone(WidgetTester tester) {
  tester.view.physicalSize = const Size(420, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _reverse(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    _switch,
    200,
    scrollable: find
        .descendant(
            of: find.byType(SectionScrollView),
            matching: find.byType(Scrollable))
        .first,
  );
  await tester.tap(_switch);
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

LiveRunMap _map(WidgetTester tester) =>
    tester.widget(find.byType(LiveRunMap, skipOffstage: false));

void main() {
  setUpAll(() => dotenv.loadFromString(isOptional: true));
  tearDown(() => pendingStartRunWithRoute.value = null);

  testWidgets('the start, the finish and the way between are on the map and in '
      'words before Start', (tester) async {
    _tallPhone(tester);
    await _pump(tester);
    expect(find.byType(RouteArrowsLayer), findsOneWidget);
    expect(find.byKey(const ValueKey('route-end-start')), findsOneWidget);
    expect(find.byKey(const ValueKey('route-end-finish')), findsOneWidget);
    expect(find.textContaining('green arrow', skipOffstage: false),
        findsOneWidget);
  });

  testWidgets('a loop has one flag and says it ends where it starts',
      (tester) async {
    _tallPhone(tester);
    await _pump(tester,
        route: _route(line: const [
          cm.Waypoint(lat: 10, lng: 20),
          cm.Waypoint(lat: 10.005, lng: 20),
          cm.Waypoint(lat: 10.005, lng: 20.005),
          cm.Waypoint(lat: 10, lng: 20),
        ]));
    expect(find.byKey(const ValueKey('route-end-finish')), findsNothing);
    expect(find.textContaining('green flag', skipOffstage: false),
        findsOneWidget);
  });

  testWidgets('reverse turns the line, the climb and what Start hands over, '
      'and leaves the route itself alone', (tester) async {
    _tallPhone(tester);
    final route = _route();
    await _pump(tester, route: route);
    expect(find.text('35', skipOffstage: false), findsOneWidget);
    await _reverse(tester);
    expect(_map(tester).plannedRoute!.first.lat, 10.01);
    expect(find.text('5', skipOffstage: false), findsOneWidget,
        reason: 'a 35 m climb that ends 30 m up comes down 35 and climbs 5');

    await tester.tap(find.text('Start run'));
    final handed = pendingStartRunWithRoute.value!;
    expect((handed.id, handed.reversed), ('r1', true));
    expect(handed.waypoints.first.lat, 10.01);
    expect(route.waypoints.first.lat, 10);
    expect(handed.asSaved.waypoints.first.lat, 10);

    await _reverse(tester);
    await tester.tap(find.text('Start run'));
    expect(pendingStartRunWithRoute.value!.reversed, isFalse);
    expect(pendingStartRunWithRoute.value!.waypoints.first.lat, 10);
  });

  testWidgets('reverse moves the markers, leaves out an elapsed cut-off and '
      'closes them to editing', (tester) async {
    _tallPhone(tester);
    await _pump(tester);
    expect(find.textContaining('1:00:00', skipOffstage: false), findsOneWidget);
    expect(find.text('0.1 km', skipOffstage: false), findsOneWidget);
    expect(find.byTooltip('Edit marker', skipOffstage: false), findsOneWidget);
    await _reverse(tester);
    expect(find.text('1.0 km', skipOffstage: false), findsOneWidget);
    expect(find.textContaining('1:00:00', skipOffstage: false), findsNothing);
    expect(find.byTooltip('Edit marker', skipOffstage: false), findsNothing);
    expect(
        find.textContaining('left out, because they belong',
            skipOffstage: false),
        findsOneWidget);
  });

  testWidgets('a park course goes one way', (tester) async {
    _tallPhone(tester);
    await _pump(tester,
        route: _route(official: true),
        api: _Api(parkCourse: true, uid: 'viewer'),
        isOwner: false);
    expect(_switch, findsNothing);
    expect(find.byKey(const ValueKey('route-end-start')), findsOneWidget);
  });

  testWidgets('a bookmarked route starts on the line the page shows',
      (tester) async {
    _tallPhone(tester);
    await _pump(tester,
        route: _route(line: const []),
        api: _Api(uid: 'viewer'),
        isOwner: false);
    await tester.tap(find.text('Start run'));
    expect(pendingStartRunWithRoute.value!.waypoints, hasLength(3));
  });

  testWidgets('markers an import brought are listed before the route syncs',
      (tester) async {
    _tallPhone(tester);
    final store = _WaitingStore();
    await _pump(tester, store: store, api: _Api());
    expect(find.text('Spring', skipOffstage: false), findsNWidgets(2),
        reason: 'on the map and in the list');
    expect(find.text('Gate', skipOffstage: false), findsNothing,
        reason: 'the server has no such route yet, so it is not asked');
    expect(find.textContaining('once the route has synced', skipOffstage: false),
        findsOneWidget);
  });

  worstCaseTestWidgets('Route detail in reverse', (tester, locale) async {
    await _pump(tester, locale: locale);
    await _reverse(tester);
    expect(tester.takeException(), isNull);
  });
}

class _WaitingStore extends LocalRouteStore {
  static const _markers = [
    PendingRouteMarker(
        id: 'p1', kind: 'aid_station', label: 'Spring', lat: 10.005, lng: 20),
  ];
  @override
  List<cm.Route> get unsyncedRoutes => [_route()];
  @override
  List<PendingRouteMarker> pendingMarkersFor(String routeId) => _markers;
}
