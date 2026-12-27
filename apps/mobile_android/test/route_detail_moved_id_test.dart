import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/roadbook_screen.dart';
import '../lib/screens/route_detail_screen.dart';
import '../lib/widgets/section_scroll_view.dart';
import 'pump_until.dart';

const _me = 'owner';
final _new = cm.restoredCopyId(_me, 'old');

cm.Route _route({List<cm.Waypoint> line = const []}) => cm.Route(
      id: 'old',
      userId: _me,
      name: 'Loop',
      waypoints: line,
      distanceMetres: 5000,
      tags: const ['hills'],
      isPublic: true,
    );

class _Api extends ApiClient {
  final List<String> calls = [];

  /// The route each side read was last made for.
  final Map<String, String> read = {};

  @override
  Future<List<cm.RoutePhotoRow>> fetchRoutePhotos(String routeId,
      {int limit = 100}) async {
    read['photos'] = routeId;
    return [];
  }

  @override
  Future<List<cm.RouteConditionRow>> fetchRouteConditions(
      String routeId) async {
    read['conditions'] = routeId;
    return [];
  }

  @override
  Future<List<cm.RouteMarkerRow>> fetchRouteMarkers(String routeId) async {
    read['markers'] = routeId;
    return [];
  }

  @override
  String? get userId => _me;

  @override
  Future<void> setRoutePublic(String routeId, bool isPublic) async =>
      calls.add('public $routeId $isPublic');

  @override
  Future<void> setRouteStar(String routeId, bool starred) async =>
      calls.add('star $routeId $starred');

  @override
  Future<void> updateRouteTags(String routeId, List<String> tags) async =>
      calls.add('tags $routeId $tags');

  @override
  Future<RouteDeleteImpact> fetchRouteDeleteImpact(String routeId) async =>
      const RouteDeleteImpact();

  @override
  Future<void> deleteRoute(String routeId) async =>
      calls.add('delete $routeId');

  @override
  Future<List<cm.RouteReviewRow>> getRouteReviews(String routeId) async => [];
}

void main() {
  setUpAll(() => dotenv.loadFromString(isOptional: true));

  late LocalRouteStore store;
  late _Api api;

  Future<void> open(WidgetTester tester,
      {List<cm.Waypoint> line = const []}) async {
    tester.view.physicalSize = const Size(800, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    final dir = Directory.systemTemp.createTempSync('route_moved_');
    addTearDown(() => dir.deleteSync(recursive: true));
    store = LocalRouteStore()..currentUserIdProvider = () => _me;
    api = _Api();
    await tester.runAsync(() async {
      await store.init(overrideDirectory: dir);
      await store.save(_route(line: line));
    });
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: Text('list')),
    ));
    tester.state<NavigatorState>(find.byType(Navigator)).push(
          MaterialPageRoute<void>(
            builder: (_) => RouteDetailScreen(
              route: _route(line: line),
              routeStore: store,
              preferences: prefs,
              apiClient: api,
              isOwner: true,
            ),
          ),
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// What a sync does while the page is open.
  Future<void> move(WidgetTester tester, {bool sent = true}) async {
    await tester.runAsync(() async {
      await store.giveNewId('old', _me);
      expect(await store.finishMove('old', _me), isTrue);
      if (sent) await store.markRouteSynced(_new);
    });
    await tester.pump();
  }

  Future<void> tap(WidgetTester tester, Finder what) async {
    if (what.evaluate().isEmpty) {
      await tester.drag(find.byType(SectionScrollView), const Offset(0, -300));
      await tester.pump();
    }
    await tester.ensureVisible(what);
    await tester.pump();
    await tester.tap(what);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> confirmDelete(WidgetTester tester,
      {Future<void> Function()? whileAsked}) async {
    await tap(tester, find.byTooltip('More'));
    await tap(tester, find.text('Delete route'));
    await pumpUntil(tester, () => find.byType(AlertDialog).evaluate().isNotEmpty,
        describe: 'the delete confirm to open');
    await whileAsked?.call();
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await pumpUntil(
        tester,
        () => !tester.state<NavigatorState>(find.byType(Navigator)).canPop(),
        describe: 'the page to close');
    await tester.runAsync(store.debugWritesSettled);
    await tester.pump(const Duration(seconds: 10));
  }

  group('a route page left open while its route gets a new id '
      '(decisions § 3435)', () {
    testWidgets('makes the route private, not the old id', (tester) async {
      await open(tester);
      await move(tester);
      await tap(tester, find.widgetWithText(SwitchListTile, 'Public route'));
      await pumpUntil(tester, () => !store.routes.single.isPublic,
          describe: 'the choice to be stored');
      await tester.runAsync(store.debugWritesSettled);
      expect(api.calls, ['public $_new false']);
      expect(store.pendingEdits, isEmpty);
    });

    testWidgets('changes its tags and star', (tester) async {
      await open(tester);
      await move(tester);
      await tap(tester, find.byIcon(Icons.cancel));
      await pumpUntil(tester, () => store.routes.single.tags.isEmpty,
          describe: 'the tags to be stored');
      await tap(tester, find.byIcon(Icons.star_border));
      await pumpUntil(tester, () => store.routes.single.isStarred,
          describe: 'the star to be stored');
      await tester.runAsync(store.debugWritesSettled);
      expect(api.calls, ['tags $_new []', 'star $_new true']);
    });

    testWidgets('keeps tags for the upload while it is not sent',
        (tester) async {
      await open(tester);
      await tap(tester, find.byIcon(Icons.cancel));
      await pumpUntil(tester, () => find.text('hills').evaluate().isEmpty,
          describe: 'the tag to go once it is stored');
      expect(store.routes.single.tags, isEmpty);
      expect(api.calls, isEmpty);
    });

    testWidgets('shares no link until the server has it, then the new one',
        (tester) async {
      final shared = <String>[];
      const channel = MethodChannel('dev.fluttercommunity.plus/share');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
          (call) async {
        shared.add('${(call.arguments as Map)['text']}');
        return 'ok';
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));
      await open(tester);
      await tap(tester, find.byKey(const ValueKey('route-share-menu')));
      await tap(tester, find.text('Share link'));
      expect(shared, isEmpty);
      await tester.pump(const Duration(seconds: 10));
      await move(tester);
      await tap(tester, find.byKey(const ValueKey('route-share-menu')));
      await tap(tester, find.text('Share link'));
      expect(shared.single, contains(_new));
    });

    testWidgets('reads its photos and reports again', (tester) async {
      await open(tester);
      await tester.drag(find.byType(SectionScrollView), const Offset(0, -900));
      await tester.pump();
      expect(api.read, containsPair('photos', 'old'));
      expect(api.read, containsPair('conditions', 'old'));
      await move(tester);
      expect(api.read, containsPair('photos', _new));
      expect(api.read, containsPair('conditions', _new));
    });

    testWidgets('reads the markers of an open crew sheet again',
        (tester) async {
      await open(tester, line: const [
        cm.Waypoint(lat: 51.5, lng: -0.1),
        cm.Waypoint(lat: 51.51, lng: -0.1),
      ]);
      await tap(tester, find.text('Roadbook (crew sheet)'));
      expect(find.byType(RoadbookScreen), findsOneWidget);
      api.read.clear();
      await move(tester);
      expect(
          tester
              .widget<RoadbookScreen>(find.byType(RoadbookScreen))
              .route
              .id,
          _new);
      expect(api.read, containsPair('markers', _new));
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('deletes it on the phone and the server', (tester) async {
      await open(tester);
      await move(tester);
      await confirmDelete(tester);
      expect(api.calls, ['delete $_new']);
      expect(store.routes, isEmpty);
    });

    testWidgets('deletes it when the id changes under the question',
        (tester) async {
      await open(tester);
      await confirmDelete(tester, whileAsked: () => move(tester));
      expect(api.calls, ['delete $_new']);
      expect(store.routes, isEmpty);
    });

    testWidgets('keeps the new id when the route is removed elsewhere',
        (tester) async {
      await open(tester);
      await tester.drag(find.byType(SectionScrollView), const Offset(0, -900));
      await tester.pump();
      await move(tester);
      api.read.clear();
      await tester.runAsync(() => store.deleteMany([_new]));
      await tester.pump();
      expect(api.read.values, isNot(contains('old')));
      expect(find.byKey(const ValueKey('route-photos-old')), findsNothing);
      expect(find.byKey(ValueKey('route-photos-$_new')), findsOneWidget);
      expect(find.byKey(ValueKey('route-conditions-$_new')), findsOneWidget);
    });

    testWidgets('leaves a delete to the next sync while the push may be out',
        (tester) async {
      await open(tester);
      await move(tester, sent: false);
      await confirmDelete(tester);
      expect(api.calls, isEmpty);
      expect(store.routes, isEmpty);
      expect(store.pendingRemoteDeletesForUser(_me), {_new});
    });
  });

  test('the page reads the route it was given in one place', () {
    final page =
        File('lib/screens/route_detail_screen.dart').readAsStringSync();
    final state = page.substring(
        page.indexOf('class _RouteDetailScreenState'),
        page.indexOf('class _RouteTagsRow extends'));
    expect(RegExp(r'\bwidget\s*\.route\b').allMatches(state), hasLength(1));
  });
}
