// A route belongs to whoever drew it, whoever is signed in when it is saved
// (decisions § 3490), and nobody's once that account is deleted (§ 3501).

import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' as cm;
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart' show FlutterMap;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/imported_run_id.dart' show ImportAccountChanged;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/screens/route_builder_screen.dart';
import '../lib/shared_file_import.dart';
import 'pump_until.dart';
import 'supabase_test_init.dart';

const _signInAgain =
    'Route saved. Sign in to the account that made it to see it.';
const _notKept = 'Route not saved. The account that made it has been deleted.';

const _marker = PendingRouteMarker(
    id: 'm-1', kind: 'water', label: 'Tap', lat: 51.5, lng: -0.1);

cm.Route _route(String id, {String userId = ''}) => cm.Route(
      id: id,
      userId: userId,
      name: id,
      waypoints: const [
        cm.Waypoint(lat: 51.5, lng: -0.1),
        cm.Waypoint(lat: 51.51, lng: -0.11),
      ],
      distanceMetres: 1500,
    );

class _Api extends ApiClient {
  String? user = 'a';

  @override
  String? get userId => user;
}

/// A phone that cannot write.
class _FullStore extends LocalRouteStore {
  @override
  Future<bool> saveMade(cm.Route route, {required String? owner}) async =>
      throw const FileSystemException('No space left on device');
}

void main() {
  late Directory dir;
  String? user;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    dotenv.loadFromString(isOptional: true);
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });

  setUp(() {
    user = 'a';
    dir = Directory.systemTemp.createTempSync('route_owner_');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('the store', () {
    Future<LocalRouteStore> open() async {
      final store = LocalRouteStore()..currentUserIdProvider = () => user;
      await store.init(overrideDirectory: dir);
      return store;
    }

    test("keeps a made route for its maker, not whoever is signed in",
        () async {
      final store = await open();
      user = 'b';
      await store.saveMade(_route('drawn'), owner: 'a');
      expect(store.ownerTag('drawn'), 'a');
      expect(store.routes, isEmpty);
      expect(store.unsyncedRoutes, isEmpty);

      final reopened = await open();
      expect(reopened.routes, isEmpty);
      user = 'a';
      expect(reopened.unsyncedRoutes.single.id, 'drawn');
    });

    test('with no maker it is the saver\'s', () async {
      final store = await open();
      expect(await store.saveMade(_route('anon'), owner: null), isTrue);
      expect(store.ownerTag('anon'), 'a');
    });

    for (final next in ['b', null]) {
      test('keeps nothing made by a deleted account, with '
          '${next ?? 'nobody'} signed in', () async {
        final store = await open();
        await store.eraseOwner('a');
        user = next;
        expect(await store.saveMade(_route('after', userId: 'a'), owner: 'a'),
            isFalse);
        expect(store.routes, isEmpty);
        expect(store.unsyncedRoutes, isEmpty);
        expect(store.ownerTag('after'), isEmpty);
        expect(File('${dir.path}/after.json').existsSync(), isFalse);

        final reopened = await open();
        user = 'b';
        expect(reopened.routes, isEmpty);
      });
    }

    test('a save already queued goes with the account', () async {
      final store = await open();
      final saving = store.saveMade(_route('drawn'), owner: 'a');
      final erasing = store.eraseOwner('a');
      await saving;
      expect(await erasing, isTrue);
      user = 'b';
      expect(store.routes, isEmpty);
      expect(File('${dir.path}/drawn.json').existsSync(), isFalse);
    });

    test('writes no page read for an account that has gone', () async {
      final store = await open();
      final readFor = store.account;
      user = 'b';
      await expectLater(
          store.savePage([_route('home', userId: 'a')], readFor: readFor),
          throwsA(isA<ImportAccountChanged>()));
      user = 'a';
      expect(store.routes, isEmpty);

      await store.savePage([_route('home', userId: 'a')], readFor: 'a');
      expect(store.routes.single.id, 'home');
      expect(store.unsyncedRoutes, isEmpty);
    });

    test('writes no route or marker of a file another account opened',
        () async {
      final store = await open();
      user = 'b';
      await expectLater(
          store.saveImported(_route('file'), const [_marker], readFor: 'a'),
          throwsA(isA<ImportAccountChanged>()));
      expect(store.routes, isEmpty);
      expect(store.pendingMarkersFor('file'), isEmpty);
    });

    test('a file opened by one account is not imported for the next',
        () async {
      final store = await open();
      final result = await saveImportedRoutes(
          store, [ImportedRoute(_route('file'))],
          readFor: 'z');
      expect(result.saved, isEmpty);
      expect(result.error, isA<ImportAccountChanged>());
      expect(store.routes, isEmpty);
    });
  });

  group('the route builder', () {
    late _Api api;
    late List<cm.Route> pushed;
    Object? popped;

    Future<LocalRouteStore> open(WidgetTester tester,
        {LocalRouteStore? given,
        Future<void> Function(cm.Route)? push}) async {
      api = _Api();
      pushed = [];
      popped = 'open';
      final store = given ?? LocalRouteStore();
      store.currentUserIdProvider = () => api.user;
      await tester.runAsync(() => store.init(overrideDirectory: dir));
      settleWritesAfterTest(store.debugWritesSettled);
      await tester.binding.setSurfaceSize(const Size(400, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: nav,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Text('home')),
      ));
      nav.currentState!
          .push<cm.Route>(MaterialPageRoute(
            builder: (_) => RouteBuilderScreen(
              apiClient: api,
              routeStore: store,
              initialCenter: const LatLng(51.5, -0.12),
              initialClubId: 'club-1',
              clubChoicesLoader: () async =>
                  const [RouteClubChoice(id: 'club-1', name: 'Harriers')],
              snapAvailableOverride: false,
              elevationFetcher: (url) async => jsonEncode({
                'elevation': [
                  for (final _
                      in (url.queryParameters['latitude'] ?? '').split(','))
                    10.0,
                ],
              }),
              saveRouteFn: push ?? (route) async => pushed.add(route),
            ),
          ))
          .then((route) => popped = route);
      await tester.pump();
      // Past the note that this build cannot snap to roads.
      await tester.pump(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 1));
      return store;
    }

    Future<void> draw(WidgetTester tester) async {
      final centre = tester.getCenter(find.byType(FlutterMap));
      for (final at in [centre, centre + const Offset(60, -60)]) {
        await tester.tapAt(at);
        await tester.pump(const Duration(seconds: 1));
      }
    }

    Future<void> askToSave(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(TextButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(
          find.descendant(
              of: find.byType(SaveRouteDialog),
              matching: find.byType(TextField)).first,
          'Canal loop');
      final public = find.byType(SwitchListTile);
      await tester.ensureVisible(public);
      await tester.pump();
      await tester.tap(public);
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> confirm(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> untilClosed(WidgetTester tester) async {
      await pumpUntil(tester, () => popped != 'open',
          describe: 'the builder to close');
      await tester.pump(const Duration(seconds: 1));
    }

    storeWidgetTest('files a drawing for who opened it, private and in no '
        'club, when another account saves it', (tester) async {
      final store = await open(tester);
      await draw(tester);
      await askToSave(tester);
      api.user = 'b';
      await confirm(tester);
      await untilClosed(tester);

      expect(popped, isNull,
          reason: 'the page underneath must not show it, or put it on a run');
      expect(find.text(_signInAgain), findsOneWidget);
      expect(pushed, isEmpty);
      expect(store.routes, isEmpty);
      api.user = 'a';
      final kept = store.unsyncedRoutes.single;
      expect(kept.name, 'Canal loop');
      expect(kept.waypoints, hasLength(2));
      expect(kept.userId, 'a');
      expect(kept.isPublic, isFalse);
      expect(kept.clubId, isNull);
      await tester.pump(const Duration(seconds: 10));
    });

    for (final next in ['b', null]) {
      storeWidgetTest('keeps nothing when the account is deleted before the '
          'save, with ${next ?? 'nobody'} signed in', (tester) async {
        final store = await open(tester);
        await draw(tester);
        await askToSave(tester);
        await tester.runAsync(() => store.eraseOwner('a'));
        api.user = next;
        await confirm(tester);
        await untilClosed(tester);

        expect(popped, isNull);
        expect(find.text(_notKept), findsOneWidget);
        expect(find.text(_signInAgain), findsNothing);
        expect(pushed, isEmpty);
        for (final viewer in ['b', null, 'a']) {
          api.user = viewer;
          expect(store.routes, isEmpty);
          expect(store.unsyncedRoutes, isEmpty);
        }
        await tester.pump(const Duration(seconds: 10));
      });
    }

    storeWidgetTest('asks for no name once the account is deleted',
        (tester) async {
      final store = await open(tester);
      await draw(tester);
      await tester.runAsync(() => store.eraseOwner('a'));
      api.user = 'b';
      await tester.tap(find.widgetWithText(TextButton, 'Save'));
      await untilClosed(tester);

      expect(popped, isNull);
      expect(find.byType(SaveRouteDialog), findsNothing);
      expect(find.text(_notKept), findsOneWidget);
      expect(store.routes, isEmpty);
      await tester.pump(const Duration(seconds: 10));
    });

    storeWidgetTest('keeps what its owner chose when the session is lost',
        (tester) async {
      final store = await open(tester);
      await draw(tester);
      await askToSave(tester);
      api.user = null;
      await confirm(tester);
      await untilClosed(tester);

      expect(popped, isNull);
      expect(find.text(_signInAgain), findsOneWidget);
      expect(pushed, isEmpty);
      api.user = 'a';
      final kept = store.unsyncedRoutes.single;
      expect(kept.isPublic, isTrue);
      expect(kept.clubId, 'club-1');
      await tester.pump(const Duration(seconds: 10));
    });

    storeWidgetTest('a push that lands after a change of account leaves the '
        'route with who sent it', (tester) async {
      final store = await open(tester, push: (route) async => api.user = 'b');
      await draw(tester);
      await askToSave(tester);
      await confirm(tester);
      await untilClosed(tester);

      expect(popped, isNull);
      expect(store.routes, isEmpty);
      api.user = 'a';
      expect(store.routes.single.userId, 'a');
      expect(store.unsyncedRoutes, isEmpty);
      await tester.pump(const Duration(seconds: 10));
    });

    storeWidgetTest('sends and hands back a route saved by who drew it',
        (tester) async {
      final store = await open(tester);
      await draw(tester);
      await askToSave(tester);
      await confirm(tester);
      await untilClosed(tester);

      expect((popped! as cm.Route).name, 'Canal loop');
      expect(pushed.single.isPublic, isTrue);
      expect(pushed.single.clubId, 'club-1');
      expect(store.unsyncedRoutes, isEmpty);
      expect(store.routes.single.userId, 'a');
      await tester.pump(const Duration(seconds: 10));
    });

    storeWidgetTest('a save that fails keeps the drawing on screen',
        (tester) async {
      await open(tester, given: _FullStore());
      await draw(tester);
      await askToSave(tester);
      await confirm(tester);
      await tester.pump();

      expect(find.byType(RouteBuilderScreen), findsOneWidget);
      expect(find.text('Couldn\'t save "Canal loop" as a route.'),
          findsOneWidget);
      expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, 'Save'))
              .onPressed,
          isNotNull);
      expect(pushed, isEmpty);
      await tester.pump(const Duration(seconds: 10));
    });
  });

  // The compiler cannot see a caller that goes by whoever is signed in at the
  // write, so the ones that may are listed.
  test('nothing else writes a route without saying whose it is', () {
    const allowed = {'lib/backup.dart: routeStore.save('};
    final found = <String>{};
    for (final file in Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) =>
            f.path.endsWith('.dart') &&
            !f.path.endsWith('/local_route_store.dart'))) {
      final code = file
          .readAsLinesSync()
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      for (final m
          in RegExp(r'\brouteStore\s*\.save\(|\.saveBatch\(').allMatches(code)) {
        found.add('${file.path}: ${m[0]}');
      }
    }
    expect(found, allowed);
  });
}
