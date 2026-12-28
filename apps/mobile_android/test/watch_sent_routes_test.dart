import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/apple_watch_route_bridge.dart';
import '../lib/local_route_store.dart';
import '../lib/offline_store_wipe.dart';
import '../lib/watch_ingest_queue.dart';
import '../lib/watch_sent_routes.dart';

// A run followed on the Apple Watch is linked to its route only when the
// route is one this phone put on the watch (issue #1636).

const _routeA = '3f2b8c1e-5a47-4d0b-9c36-1e7a2b9d4f10';
const _routeB = '9d1c7e52-0b3f-4a68-8e21-6c5f4d3b2a19';

class _FakeApi extends ApiClient {
  final List<Run> saved = [];

  @override
  String? get userId => 'user-1';

  @override
  Future<void> saveRun(Run run,
      {bool? isPublic, bool followersOnly = false}) async {
    saved.add(run);
  }
}

class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Paths(this.dir);
  final String dir;
  @override
  Future<String?> getApplicationDocumentsPath() async => dir;
}

Map<String, dynamic> _payload({Object? routeId}) => {
      'id': '11111111-2222-4333-8444-555555555555',
      'started_at': '2026-12-16T08:00:00Z',
      'duration_s': 1800,
      'distance_m': 5000.0,
      'source': 'watch',
      'activity_type': 'run',
      'track': '[]',
      if (routeId != null) 'route_id': routeId,
    };

/// Waits on the real event loop for [done], which the channel reply and the
/// writes behind it reach in their own time. Gives up quietly: the
/// expectations after it say what never happened.
Future<void> _until(Future<bool> Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!await done() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('runFromWatchPayload route link', () {
    test('a route the phone sent is linked', () {
      final run = runFromWatchPayload(
        _payload(routeId: _routeA),
        sentRouteIds: {_routeA},
      );
      expect(run.routeId, _routeA);
    });

    test('a route the phone never sent is dropped, and the run kept', () {
      final run = runFromWatchPayload(
        _payload(routeId: _routeB),
        sentRouteIds: {_routeA},
      );
      expect(run.routeId, isNull);
      expect(run.distanceMetres, 5000.0);
    });

    test('with nothing known as sent, no id is trusted', () {
      expect(runFromWatchPayload(_payload(routeId: _routeA)).routeId, isNull);
    });

    test('an id that is not a uuid is dropped even if listed', () {
      for (final bad in <Object>['1765880000000', '', 'park_course:x', 42, true]) {
        final run = runFromWatchPayload(
          _payload(routeId: bad),
          sentRouteIds: {'$bad'},
        );
        expect(run.routeId, isNull, reason: '$bad');
      }
    });

    test('a run that followed no route has none', () {
      expect(
        runFromWatchPayload(_payload(), sentRouteIds: {_routeA}).routeId,
        isNull,
      );
    });

    test('the id is matched whatever its letter case', () {
      final run = runFromWatchPayload(
        _payload(routeId: _routeA.toUpperCase()),
        sentRouteIds: {_routeA},
      );
      expect(run.routeId, _routeA);
    });
  });

  group('WatchSentRoutes', () {
    test('records ids newest first, once each, uuids only', () async {
      await WatchSentRoutes.record([_routeA]);
      await WatchSentRoutes.record([_routeB, _routeA, 'not-a-uuid', '']);
      final prefs = await SharedPreferences.getInstance();
      expect(
        jsonDecode(prefs.getString(WatchSentRoutes.prefsKey)!),
        [_routeB, _routeA],
      );
      expect(await WatchSentRoutes.load(), {_routeA, _routeB});
    });

    test('keeps at most maxIds, dropping the oldest', () async {
      String id(int i) =>
          '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}';
      for (var i = 0; i < WatchSentRoutes.maxIds + 5; i++) {
        await WatchSentRoutes.record([id(i)]);
      }
      final sent = await WatchSentRoutes.load();
      expect(sent, hasLength(WatchSentRoutes.maxIds));
      expect(sent, isNot(contains(id(0))));
      expect(sent, contains(id(WatchSentRoutes.maxIds + 4)));
    });

    test('an unreadable list is no ids, and the next push replaces it',
        () async {
      SharedPreferences.setMockInitialValues(
          {WatchSentRoutes.prefsKey: '{not json'});
      expect(await WatchSentRoutes.load(), isEmpty);
      await WatchSentRoutes.record([_routeA]);
      expect(await WatchSentRoutes.load(), {_routeA});
    });
  });

  group('what the phone sends is what it will accept back', () {
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('run_app/watch_route'),
        (call) async {
          calls.add(call);
          return null;
        },
      );
    });

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('run_app/watch_route'), null);
    });

    const points = [
      Waypoint(lat: 47.37, lng: 8.54),
      Waypoint(lat: 47.371, lng: 8.541),
    ];

    test('an armed route is recorded', () async {
      await AppleWatchRouteBridge.push(
        id: _routeA,
        name: 'River loop',
        distanceMetres: 5000,
        points: points,
      );
      expect(await WatchSentRoutes.load(), {_routeA});
    });

    test('a park course line is not', () async {
      await AppleWatchRouteBridge.push(
        id: _routeA,
        name: 'Park 5K',
        distanceMetres: 5000,
        points: points,
        parkCourse: const {'id': 'course'},
      );
      expect(await WatchSentRoutes.load(), isEmpty);
    });

    test('the picker list is recorded', () async {
      final ok = await AppleWatchRouteBridge.pushSavedRoutes(
        AppleWatchRouteBridge.encodeSavedRoutesForWatch([
          Route(
            id: _routeA,
            userId: 'u',
            name: 'A',
            waypoints: points,
            distanceMetres: 5000,
            isStarred: true,
          ),
          Route(
            id: _routeB,
            userId: 'u',
            name: 'B',
            waypoints: points,
            distanceMetres: 5000,
            isStarred: true,
          ),
        ]),
      );
      expect(ok, isTrue);
      expect(await WatchSentRoutes.load(), {_routeA, _routeB});
    });

    test('a sign-out keeps the ids of the routes it leaves on the watch',
        () async {
      final dir = Directory.systemTemp.createTempSync('watch_sent_signout_');
      addTearDown(() => dir.deleteSync(recursive: true));
      String? signedIn;
      final store = LocalRouteStore()..currentUserIdProvider = () => signedIn;
      await store.init(overrideDirectory: dir);
      Route starred(String id, String userId) => Route(
            id: id,
            userId: userId,
            name: id,
            waypoints: points,
            distanceMetres: 5000,
            isStarred: true,
          );
      await store.save(starred(_routeB, ''));
      signedIn = 'u';
      await store.save(starred(_routeA, 'u'));
      final bridge = AppleWatchRouteBridge()..attach(store);
      addTearDown(bridge.detach);
      await _until(() async =>
          (await WatchSentRoutes.load()).containsAll({_routeA, _routeB}));

      signedIn = null;
      calls.clear();
      final plans = Completer<void>();
      final wipe = wipeRouteLeftovers(roadbookPlans: () => plans.future);
      bridge.attach(store);
      await _until(() async =>
          setEquals(await WatchSentRoutes.load(), {_routeB}));
      plans.complete();
      await wipe;

      expect(
        [
          for (final r in calls.single.arguments['saved_routes'] as List)
            (r as Map)['route_id'],
        ],
        [_routeB],
      );
      expect(await WatchSentRoutes.load(), {_routeB});
    });

    test('a clear is not undone by a record already under way', () async {
      final record = WatchSentRoutes.record([_routeA]);
      final clear = WatchSentRoutes.clear();
      await Future.wait([record, clear]);
      expect(await WatchSentRoutes.load(), isEmpty);
    });

    /// Has the watch side answer [method] only once the account has signed out.
    void signOutDuring(String method) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('run_app/watch_route'),
          (call) async {
            calls.add(call);
            if (call.method == method) await WatchSentRoutes.clear();
            return null;
          },
        );

    test('a list answered after the sign-out is not recorded', () async {
      signOutDuring('push_saved');
      expect(
        await AppleWatchRouteBridge.pushSavedRoutes([
          {'route_id': _routeA},
        ]),
        isTrue,
      );
      expect(await WatchSentRoutes.load(), isEmpty);
    });

    test('a route answered after the sign-out is not recorded', () async {
      signOutDuring('push');
      await AppleWatchRouteBridge.push(
        id: _routeA,
        name: 'River loop',
        distanceMetres: 5000,
        points: points,
      );
      expect(await WatchSentRoutes.load(), isEmpty);
    });

    test('a sign-out before the route is sent keeps it off the watch',
        () async {
      signOutDuring('push_park_course');
      await expectLater(
        AppleWatchRouteBridge.push(
          id: _routeA,
          name: 'Park 5K',
          distanceMetres: 5000,
          points: points,
          parkCourse: const {'course_id': 'course'},
        ),
        throwsA(isA<PlatformException>()
            .having((e) => e.code, 'code', 'signed_out')),
      );
      expect(calls.map((c) => c.method), ['push_park_course']);
      expect(await AppleWatchRouteBridge.armedParkCourse(), isNull);
    });

    test('a push the native side refuses records nothing', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('run_app/watch_route'),
        (call) async => throw PlatformException(code: 'refused'),
      );
      expect(await AppleWatchRouteBridge.pushSavedRoutes(const []), isFalse);
      await expectLater(
        AppleWatchRouteBridge.push(
          id: _routeA,
          name: 'x',
          distanceMetres: 1,
          points: points,
        ),
        throwsA(isA<PlatformException>()),
      );
      expect(await WatchSentRoutes.load(), isEmpty);
    });
  });

  group('the queue', () {
    late Directory tmp;
    late WatchIngestQueue queue;
    late _FakeApi api;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('watch_sent_routes_test_');
      PathProviderPlatform.instance = _Paths(tmp.path);
      queue = WatchIngestQueue();
      await queue.init();
      api = _FakeApi();
    });

    tearDown(() => tmp.deleteSync(recursive: true));

    Future<Run> drained(Map<String, dynamic> payload) async {
      expect(await queue.enqueue(payload, owner: 'user-1'), isTrue);
      await queue.drain(api);
      return api.saved.single;
    }

    test('saves a watch run linked to a route the phone sent', () async {
      await WatchSentRoutes.record([_routeA]);
      expect((await drained(_payload(routeId: _routeA))).routeId, _routeA);
    });

    test('saves a watch run without a link once the sent ids are cleared',
        () async {
      await WatchSentRoutes.record([_routeA]);
      await WatchSentRoutes.clear();
      expect(await WatchSentRoutes.load(), isEmpty);
      expect((await drained(_payload(routeId: _routeA))).routeId, isNull);
      await WatchSentRoutes.record([_routeB]);
      expect(await WatchSentRoutes.load(), {_routeB});
    });

    test('saves a watch run without a link it cannot vouch for', () async {
      await WatchSentRoutes.record([_routeA]);
      final run = await drained(_payload(routeId: _routeB));
      expect(run.routeId, isNull);
      expect(run.id, '11111111-2222-4333-8444-555555555555');
    });
  });
}
