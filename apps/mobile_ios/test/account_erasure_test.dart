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

import '../lib/account_erasure.dart';
import '../lib/account_erasure_markers.dart';
import '../lib/background_sync.dart';
import '../lib/last_browse_fix.dart' show kLastBrowseFixKey;
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/map_view_memory.dart' show kExploreViewKey;
import '../lib/offline_store_wipe.dart' show wipeInProgressRecording;
import '../lib/screens/roadbook_screen.dart' show roadbookPlanPrefsKey;
import '../lib/sent_maps_store.dart';
import '../lib/strava_import_service.dart';
import '../lib/watch_ingest_queue.dart';
import '../lib/watch_sent_routes.dart';

// Deleting an account removes what sign-out keeps for it on this phone, and
// nothing of anybody else's (decisions § 3177).

const _gone = '11111111-1111-4111-8111-111111111111';
const _other = '22222222-2222-4222-8222-222222222222';

class _Paths extends PathProviderPlatform with MockPlatformInterfaceMixin {
  _Paths(this.root);
  final String root;

  String _dir(String name) =>
      (Directory('$root/$name')..createSync(recursive: true)).path;

  @override
  Future<String?> getApplicationDocumentsPath() async => _dir('documents');
  @override
  Future<String?> getApplicationSupportPath() async => _dir('support');
  @override
  Future<String?> getTemporaryPath() async => _dir('temp');
}

class _Api extends ApiClient {
  String? user = _gone;
  Set<String> owned = {};
  bool ownedFails = false;
  bool signOutFails = false;
  bool signOutKeepsSession = false;
  int signOuts = 0;

  /// What Auth says of the account's own token; null is no answer.
  bool? gone = false;
  int goneAsked = 0;
  final List<String> sent = [];

  /// Null is a server without the ticket, or no connection.
  String? ticket;

  /// What the ticket is answered; null is no answer.
  bool? ticketGone;
  final List<(String, String)> ticketAsked = [];

  @override
  String? get userId => user;

  @override
  Future<String> deletionTicket() async =>
      ticket ?? (throw Exception('no ticket'));

  @override
  Future<bool> accountIsGoneByTicket(String userId, String ticket) async {
    ticketAsked.add((userId, ticket));
    return ticketGone ?? (throw Exception('no answer'));
  }

  @override
  Future<Set<String>> fetchOwnedRunIds() async {
    if (ownedFails) throw Exception('offline');
    return owned;
  }

  @override
  Future<bool> accountIsGone(String userId) async {
    goneAsked++;
    return gone ?? (throw Exception('offline'));
  }

  @override
  Future<void> signOut() async {
    signOuts++;
    if (!signOutKeepsSession) user = null;
    if (signOutFails) throw Exception('offline');
  }

  @override
  Future<RunPushOutcome> saveRunsBatch(
    List<Run> runs, {
    int uploadConcurrency = 8,
    int rowChunkSize = 100,
    void Function(int saved)? onProgress,
  }) async {
    sent.addAll(runs.map((r) => r.id));
    return RunPushOutcome(retryable: const {}, blocked: const {});
  }
}

Run _run(String id, {String? owner}) => Run(
      id: id,
      startedAt: DateTime(2026, 4, 10, 8),
      duration: const Duration(minutes: 25),
      distanceMetres: 5000,
      track: const [],
      source: RunSource.app,
      metadata: owner == null ? null : {'created_by_user_id': owner},
    );

Route _route(String id, {String userId = ''}) => Route(
      id: id,
      userId: userId,
      name: 'Park loop',
      waypoints: const [
        Waypoint(lat: 47.37, lng: 8.54),
        Waypoint(lat: 47.371, lng: 8.541),
      ],
      distanceMetres: 5000,
      isPublic: false,
      isStarred: false,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late _Api api;
  late LocalRunStore runs;
  late LocalRouteStore routes;
  late WatchIngestQueue watch;
  late AccountErasureMarkers markers;
  late List<String> offlineMapsDeleted;

  Directory runsDir() => Directory('${root.path}/documents/runs');
  File runFile(String id) => File('${runsDir().path}/$id.json');
  File strava() => File('${root.path}/support/strava_import.json');

  /// The app starting again over what is on disk.
  Future<void> open() async {
    runs = LocalRunStore();
    await runs.init(overrideDirectory: runsDir());
    runs.currentUserIdProvider = () => api.user;
    routes = LocalRouteStore();
    await routes.init(
        overrideDirectory: Directory('${root.path}/documents/routes'));
    routes.currentUserIdProvider = () => api.user;
    watch = WatchIngestQueue();
    await watch.init();
    markers = await AccountErasureMarkers.open();
  }

  AccountErasure erasure({
    Map<String, Future<void> Function(String)> deviceWide = const {},
    Map<String, Future<void> Function(String)> settings = const {},
  }) =>
      AccountErasure(
        markers: markers,
        api: api,
        runStore: runs,
        routeStore: routes,
        watchQueue: watch,
        stravaImport: StravaImportService.of(runs),
        deviceWide: deviceWide,
        settings: settings,
        deleteOfflineMap: (id) async => offlineMapsDeleted.add(id),
      );

  Future<void> saveRunsAs(String? user, List<String> ids) async {
    final signedIn = api.user;
    api.user = user;
    for (final id in ids) {
      await runs.save(_run(id));
    }
    api.user = signedIn;
  }

  /// As a build that did not tag pulled runs left it.
  Future<void> pullUntagged(String id) async {
    runs.currentUserIdProvider = null;
    await runs.saveFromRemote(_run(id));
    runs.currentUserIdProvider = () => api.user;
  }

  /// Read off the disk: the store hides a tagged run from whoever is not its
  /// owner, so an empty list there proves nothing.
  Set<String> runsLeft() => {
        for (final id in [
          'mine', 'theirs', 'pulled', 'signed-out', 'a', 'b', //
        ])
          if (runFile(id).existsSync()) id,
      };

  setUp(() async {
    root = Directory.systemTemp.createTempSync('account_erasure_');
    runsDir().createSync(recursive: true);
    PathProviderPlatform.instance = _Paths(root.path);
    SharedPreferences.setMockInitialValues({});
    offlineMapsDeleted = [];
    api = _Api();
    await open();
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('two accounts on one phone: only the deleted one goes', () async {
    await saveRunsAs(_gone, ['mine']);
    await saveRunsAs(_other, ['theirs']);
    await routes.save(_route('my-route', userId: _gone));
    api.user = _other;
    await routes.save(_route('their-route', userId: _other));
    api.user = _gone;
    await watch.enqueue({'id': 'w-mine'}, owner: _gone);
    await watch.enqueue({'id': 'w-theirs'}, owner: _other);
    await watch.setLastKnownOwner(_gone);
    for (final owner in [_gone, _other]) {
      File('${runsDir().path}/import_heart_rate/$owner/stored-$owner.hr.json.gz')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1]);
    }

    final prefs = await SharedPreferences.getInstance();
    for (final id in ['my-route', 'their-route']) {
      await prefs.setString(roadbookPlanPrefsKey(id), '{"goal_s":14400}');
    }

    final e = erasure();
    await e.prepare(_gone);
    expect(await e.eraseConfirmed(_gone), isTrue);

    expect(
      prefs.getKeys().where((k) => k.startsWith('roadbook_plan.')),
      [roadbookPlanPrefsKey('their-route')],
    );
    expect(api.user, isNull);
    expect(runsLeft(), {'theirs'});
    expect(routes.ownerTag('their-route'), _other);
    expect(routes.ownerTag('my-route'), isEmpty);
    expect(File('${root.path}/documents/routes/my-route.json').existsSync(),
        isFalse);
    expect(File('${root.path}/documents/routes/their-route.json').existsSync(),
        isTrue);
    expect(offlineMapsDeleted, ['my-route']);
    expect(Directory('${runsDir().path}/import_heart_rate/$_gone').existsSync(),
        isFalse);
    expect(
        Directory('${runsDir().path}/import_heart_rate/$_other').existsSync(),
        isTrue);
    final waiting = Directory('${root.path}/documents/watch_ingest_queue')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .map((f) => jsonDecode(f.readAsStringSync()) as Map)
        .toList();
    expect(waiting.map((w) => w['intended_owner_user_id']), [_other]);
    expect(watch.debugLastKnownOwner, isNull);
    expect(markers.any, isFalse);

    api.user = _other;
    await open();
    expect([for (final s in runs.summaries) s.id], ['theirs']);
  });

  test('untagged runs: the account\'s own go, signed-out ones stay', () async {
    await pullUntagged('pulled');
    await saveRunsAs(null, ['signed-out']);
    api.owned = {'pulled'};

    final e = erasure();
    await e.prepare(_gone);
    expect(runsLeft(), {'pulled', 'signed-out'},
        reason: 'asking what the account owns removes nothing');
    expect(await e.eraseConfirmed(_gone), isTrue);

    expect(runsLeft(), {'signed-out'});
  });

  test('a pulled run is still known for the account\'s after a kill',
      () async {
    await pullUntagged('pulled');
    api.owned = {'pulled'};
    await erasure().prepare(_gone);
    markers.write(_gone);

    await open();
    await erasure().resume();
    expect(runsLeft(), isEmpty);
    expect(markers.any, isFalse);
  });

  test('a failed deletion removes nothing', () async {
    await saveRunsAs(_gone, ['mine']);
    api.ownedFails = true;
    await erasure().prepare(_gone);

    // `deleteAccount` threw, so eraseConfirmed is never reached. A restart
    // must not take the preparation for a confirmation.
    await open();
    await erasure().resume();
    expect(runsLeft(), {'mine'});
    expect(api.signOuts, 0);
  });

  // The app closing between the request and its answer (#1691).
  group('a deletion whose answer was lost', () {
    Future<void> askedThenClosed() async {
      await saveRunsAs(_gone, ['mine']);
      await erasure().prepare(_gone);
      expect(markers.any, isFalse, reason: 'asked for is not confirmed');
      await open();
    }

    test('is finished at the next start once the account is known gone',
        () async {
      await saveRunsAs(_other, ['theirs']);
      await askedThenClosed();
      api.gone = true;
      await erasure().resume();

      expect(runsLeft(), {'theirs'});
      expect(api.user, isNull);
      expect(markers.any, isFalse);
      expect(markers.unconfirmed, isEmpty);
    });

    test('erases nothing unless the account is proven gone, and asks once',
        () async {
      await askedThenClosed();
      await erasure().resume();
      await open();
      api.gone = true;
      await erasure().resume();

      expect(api.goneAsked, 1);
      expect(runsLeft(), {'mine'});
      expect(api.signOuts, 0);
    });

    test('without an answer erases nothing and asks at the next start',
        () async {
      await askedThenClosed();
      api.gone = null;
      await erasure().resume();
      expect(runsLeft(), {'mine'});

      await open();
      api.gone = true;
      await erasure().resume();
      expect(runsLeft(), isEmpty);
    });

    test('is dropped unasked after a day, when nothing can prove it', () async {
      await askedThenClosed();
      Directory('${root.path}/documents/account_erasure_unconfirmed')
          .listSync()
          .whereType<File>()
          .single
          .setLastModifiedSync(
              DateTime.now().subtract(const Duration(hours: 25)));
      api.gone = true;
      await erasure().resume();
      expect(api.goneAsked, 0);
      expect(markers.unconfirmed, isEmpty);
      expect(runsLeft(), isNotEmpty);
    });

    test('is dropped unasked when the account is no longer signed in',
        () async {
      for (final now in [null, _other]) {
        api.user = _gone;
        await askedThenClosed();
        api
          ..user = now
          ..gone = true;
        await erasure().resume();
        expect(runsLeft(), {'mine'});
        expect(markers.unconfirmed, isEmpty);
      }
      expect(api.goneAsked, 0);
    });
  });

  // The same, once the access token that could prove it has expired (§ 3421).
  group('a deletion whose answer was lost and whose session has ended', () {
    File note() => File(
        '${root.path}/documents/account_erasure_unconfirmed/$_gone');

    void asked(Duration ago) =>
        note().setLastModifiedSync(DateTime.now().subtract(ago));

    Future<void> askedThenSignedOut({Duration ago = Duration.zero}) async {
      api.ticket = 'ticket-1';
      await saveRunsAs(_gone, ['mine']);
      await saveRunsAs(_other, ['theirs']);
      await saveRunsAs(null, ['signed-out']);
      await erasure().prepare(_gone);
      asked(ago);
      api.user = null;
      await open();
    }

    test('erases the account\'s, and nobody else\'s, on a definite yes',
        () async {
      await askedThenSignedOut(ago: const Duration(days: 40));
      api.ticketGone = true;
      await erasure().resume();

      expect(api.ticketAsked, [(_gone, 'ticket-1')]);
      expect(runsLeft(), {'theirs', 'signed-out'});
      expect(markers.unconfirmed, isEmpty);
      expect(markers.any, isFalse);
    });

    test('a session that ended is not a deletion: no answer erases nothing',
        () async {
      await askedThenSignedOut(ago: const Duration(days: 40));
      for (var start = 0; start < 3; start++) {
        await erasure().resume();
        await open();
      }
      expect(runsLeft(), {'mine', 'theirs', 'signed-out'});
      expect(markers.unconfirmed, [_gone], reason: 'asked again next time');
    });

    test('an account that still exists ends the question', () async {
      await askedThenSignedOut(ago: const Duration(hours: 1));
      api.ticketGone = false;
      await erasure().resume();
      expect(markers.unconfirmed, isEmpty);
      api.ticketGone = true;
      await erasure().resume();
      expect(runsLeft(), {'mine', 'theirs', 'signed-out'});
    });

    test('but not while the deletion may still be running', () async {
      await askedThenSignedOut(ago: const Duration(minutes: 1));
      api.ticketGone = false;
      await erasure().resume();
      expect(markers.unconfirmed, [_gone]);
      expect(runsLeft(), contains('mine'));
    });

    test('unanswered for three months, it is asked once more and dropped',
        () async {
      await askedThenSignedOut(ago: const Duration(days: 91));
      await erasure().resume();
      expect(api.ticketAsked, hasLength(1));
      expect(markers.unconfirmed, isEmpty);
      expect(runsLeft(), contains('mine'));
    });

    test('leaves what was written since, by the next account or by nobody',
        () async {
      for (final now in [null, _other]) {
        await askedThenSignedOut(ago: const Duration(days: 2));
        api
          ..user = now
          ..ticketGone = true;
        final before = File('${root.path}/documents/gym/before.json')
          ..createSync(recursive: true)
          ..setLastModifiedSync(
              DateTime.now().subtract(const Duration(days: 3)));
        final since = File('${root.path}/documents/gym/since.json')
          ..createSync();
        final emptied = <String>[];
        Future<void> body(String _) async => emptied.add('x');

        await erasure(settings: {'s': body}, deviceWide: {'d': body}).resume();

        expect(runsLeft(), isNot(contains('mine')));
        expect(emptied, isEmpty);
        expect(before.existsSync(), isFalse);
        expect(since.existsSync(), isTrue);
        expect(api.user, now);
      }
    });

    test('killed half way, the next start still leaves what is new', () async {
      await askedThenSignedOut(ago: const Duration(days: 2));
      markers.write(_gone, endedBy: markers.askedAt(_gone));
      final since = File('${root.path}/documents/gym/since.json')
        ..createSync(recursive: true);
      var emptied = false;

      await AccountErasureMarkers.sweepAtLaunch();
      await open();
      await erasure(settings: {'s': (_) async => emptied = true}).resume();

      expect(runsLeft(), {'theirs', 'signed-out'});
      expect(since.existsSync(), isTrue);
      expect(emptied, isFalse);
    });

    test('still signed in here, the whole erasure runs', () async {
      await askedThenSignedOut();
      api
        ..user = _gone
        ..ticketGone = true;
      final emptied = <String>[];
      await erasure(
        settings: {'s': (_) async => emptied.add('settings')},
        deviceWide: {'d': (_) async => emptied.add('device')},
      ).resume();
      expect(emptied, ['settings', 'device']);
      expect(api.user, isNull);
      expect(runsLeft(), isNot(contains('mine')));
    });

    test('a retry that gets no ticket keeps the first one', () async {
      api.ticket = 'ticket-1';
      await erasure().prepare(_gone);
      api.ticket = null;
      await erasure().prepare(_gone);
      expect(markers.ticketFor(_gone), 'ticket-1');
    });

    test('a confirmed deletion leaves no ticket behind', () async {
      api.ticket = 'ticket-1';
      final e = erasure();
      await e.prepare(_gone);
      await e.eraseConfirmed(_gone);
      expect(note().existsSync(), isFalse);
    });
  });

  test('asking again keeps what the first try learnt of the account\'s runs',
      () async {
    api.owned = {'pulled'};
    final e = erasure();
    await e.prepare(_gone);
    await pullUntagged('pulled');
    api.owned = {};
    await e.prepare(_gone);
    expect(await e.eraseConfirmed(_gone), isTrue);
    expect(runsLeft(), isEmpty);
    expect(markers.unconfirmed, isEmpty);
  });

  test('killed half way, the next start finishes', () async {
    await saveRunsAs(_gone, ['a', 'b']);
    await saveRunsAs(_other, ['theirs']);
    final gym = File('${root.path}/documents/gym/row.json')
      ..createSync(recursive: true);
    markers.write(_gone);
    runFile('a').deleteSync();

    await AccountErasureMarkers.sweepAtLaunch();
    expect(gym.existsSync(), isFalse);
    await open();
    await erasure().resume();

    expect(api.user, isNull, reason: 'killed before the sign-out');
    expect(runsLeft(), {'theirs'});
    expect(markers.any, isFalse);
  });

  test('a resumed erasure does not touch who is signed in now, nor their files',
      () async {
    await saveRunsAs(_gone, ['mine']);
    markers.write(_gone);
    api.user = _other;
    final marker = File('${root.path}/documents/account_erasure/$_gone');
    final confirmed = DateTime.now().subtract(const Duration(hours: 1));
    marker.setLastModifiedSync(confirmed);
    final old = File('${root.path}/documents/gym/old.json')
      ..createSync(recursive: true)
      ..setLastModifiedSync(confirmed.subtract(const Duration(minutes: 5)));
    final since = File('${root.path}/documents/gym/since.json')..createSync();
    var wiped = false;

    await erasure(deviceWide: {'gym': (_) async => wiped = true}).resume();

    expect(api.user, _other);
    expect(api.signOuts, 0);
    expect(wiped, isFalse);
    expect(old.existsSync(), isFalse);
    expect(since.existsSync(), isTrue);
    expect(runsLeft(), isEmpty);
  });

  test('one store failing stops no other, and the next start retries',
      () async {
    await saveRunsAs(_gone, ['mine']);
    await routes.save(_route('my-route', userId: _gone));
    runs.removeRunFile = (_) => throw const FileSystemException('busy');
    var later = false;

    final done = await erasure(deviceWide: {
      'broken': (_) => throw StateError('broken'),
      'later': (_) async => later = true,
    }).eraseConfirmed(_gone);

    expect(done, isFalse);
    expect(later, isTrue);
    expect(routes.routeIdsOwnedBy(_gone), isEmpty);
    expect(api.user, isNull);
    expect(runsLeft(), {'mine'});
    expect(markers.pending, [_gone]);

    await open();
    await erasure().resume();
    expect(runFile('mine').existsSync(), isFalse);
    expect(markers.any, isFalse);
  });

  test('a sign-out that fails after dropping the session is done', () async {
    api.signOutFails = true;
    expect(await erasure().eraseConfirmed(_gone), isTrue);
  });

  test('a session that would not end is ended at the next start', () async {
    api.signOutKeepsSession = true;
    expect(await erasure().eraseConfirmed(_gone), isFalse);
    expect(markers.pending, [_gone]);
    api.signOutKeepsSession = false;
    await erasure().resume();
    expect(api.user, isNull);
    expect(markers.any, isFalse);
  });

  test('a run whose delete was asked for goes, and no record names the account',
      () async {
    await pullUntagged('asked');
    await runs.markManyPendingRemoteDelete(['asked'], ownerUserId: _gone);
    expect(await erasure().eraseConfirmed(_gone), isTrue);
    expect(runFile('asked').existsSync(), isFalse);
    expect(
        Directory('${runsDir().path}/deletes')
            .listSync()
            .where((f) => f.path.contains(_gone)),
        isEmpty);
  });

  test('the other isolate neither uploads nor brings back an erased run',
      () async {
    await saveRunsAs(_gone, ['mine']);
    final background = LocalRunStore();
    await background.init(overrideDirectory: runsDir());
    background.currentUserIdProvider = () => _gone;
    final backgroundApi = _Api();

    await erasure().eraseConfirmed(_gone);
    await runBackgroundSyncCycle(backgroundApi, background, routes);

    expect(backgroundApi.sent, isEmpty);
    expect(runFile('mine').existsSync(), isFalse);
  });

  test('a background cycle stops once an erasure is pending', () async {
    await saveRunsAs(_gone, ['mine']);
    markers.write(_gone);
    await runBackgroundSyncCycle(api, runs, routes, stopped: () => markers.any);
    expect(api.sent, isEmpty);
  });

  test('a Strava import of the account goes with its archive copy, another '
      'account\'s stays', () async {
    final archive = File('${root.path}/temp/strava.zip')
      ..createSync(recursive: true);
    strava().createSync(recursive: true);
    void saved(String owner) => strava().writeAsStringSync(
        jsonEncode({'v': 1, 'owner': owner, 'path': archive.path}));

    saved(_other);
    expect(await StravaImportService.of(runs).eraseOwner(_gone), isTrue);
    expect(strava().existsSync(), isTrue);
    expect(archive.existsSync(), isTrue);

    saved(_gone);
    expect(await StravaImportService.of(runs).eraseOwner(_gone), isTrue);
    expect(strava().existsSync(), isFalse);
    expect(archive.existsSync(), isFalse);
  });

  group('what the iPhone keeps from the watch', () {
    const channel = MethodChannel('run_app/watch_ingest');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<Map<String, Object?>> files;
    late bool fails;
    late List<String> calls;

    String iso(DateTime at) => at.toUtc().toIso8601String();
    Map<String, Object?> file(String name,
            {DateTime? started, DateTime? arrived, bool setAside = false}) =>
        {
          'name': name,
          'set_aside': setAside,
          'arrived_at': iso(arrived ?? DateTime.now()),
          if (started != null) 'started_at': iso(started),
        };
    List<Object?> names() => [for (final f in files) f['name']];

    final before = DateTime.now().subtract(const Duration(hours: 2));
    final after = DateTime.now().add(const Duration(hours: 2));

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      files = [];
      fails = false;
      calls = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (fails) throw PlatformException(code: 'inbox_unavailable');
        if (call.method == 'inbox') return files;
        final gone = call.arguments as List;
        files.removeWhere((f) => gone.contains(f['name']));
        return null;
      });
    });
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    test('goes when it is the account\'s or cannot be told from it', () async {
      await watch.setLastKnownOwner(_gone);
      files = [
        file('waiting', started: before),
        file('waiting-undated', arrived: before),
        file('aside', started: before, setAside: true),
        file('aside-undated', setAside: true),
        file('aside-garbled', setAside: true)..['started_at'] = 'soon',
      ];
      expect(await erasure().eraseConfirmed(_gone), isTrue);
      expect(names(), isEmpty);
      expect(markers.pending, isEmpty);
    });

    test('stays when it is another account\'s', () async {
      await watch.setLastKnownOwner(_other);
      await watch.setLastKnownOwner(_gone);
      files = [
        file('theirs', started: before),
        file('theirs-aside', started: before, setAside: true),
        file('undated-aside', setAside: true),
      ];
      expect(await erasure().eraseConfirmed(_gone), isTrue);
      expect(names(), ['theirs', 'theirs-aside']);
    });

    test('a run since the deletion stays, one set aside since is nobody\'s',
        () async {
      await watch.setLastKnownOwner(_gone);
      files = [
        file('since', started: after),
        file('since-aside', started: after, setAside: true),
      ];
      expect(await erasure().eraseConfirmed(_gone), isTrue);
      expect(names(), ['since']);
    });

    test('a failure leaves the deletion to the next start', () async {
      await watch.setLastKnownOwner(_gone);
      files = [file('aside', setAside: true)];
      fails = true;
      expect(await erasure().eraseConfirmed(_gone), isFalse);
      expect(markers.pending, [_gone]);

      fails = false;
      await open();
      await erasure().resume();
      expect(names(), isEmpty);
      expect(markers.pending, isEmpty);
    });

    test('Android has none and is not asked', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(await erasure().eraseConfirmed(_gone), isTrue);
      expect(calls, isEmpty);
    });

    test('the iPhone answers by the names used here', () {
      final swift = File('../mobile_ios/ios/Runner/WatchIngestBridge.swift')
          .readAsStringSync();
      final dart = File('lib/watch_ingest.dart').readAsStringSync();
      for (final method in ['inbox', 'eraseInbox']) {
        expect(swift, contains('case "$method":'));
        expect(dart, contains("'$method'"));
      }
      for (final key in ['name', 'set_aside', 'arrived_at']) {
        expect(swift, contains('"$key": '));
        expect(dart, contains("file['$key']"));
      }
      expect(swift, contains('item["started_at"] = '));
      expect(dart, contains("file['started_at']"));
      expect(swift, contains('static let unreadableReply = "unreadable"'));
    });
  });

  test('preferences: every key and entry that names the account', () async {
    const session = '{"access_token":"x","user":{"id":"$_other"}}';
    SharedPreferences.setMockInitialValues({
      'settings_cache_universal_$_gone': '{}',
      'water_ml_${_gone}_2026-12-20': 500,
      'run_app.disclosure_v1:gear:$_gone': true,
      'settings_cache_universal_$_other': '{}',
      'foreign_row_cleanup': [_gone, _other],
      'race_active_cache': jsonEncode({'user_id': _gone, 'race': 1}),
      'parkrun_barcode_cache': jsonEncode({'user_id': _other}),
      'race_pending_results': jsonEncode([
        {'user_id': _gone, 'n': 1},
        {'user_id': _other, 'n': 2},
      ]),
      'race_pending_voids': jsonEncode([
        {'user_id': _gone},
      ]),
      'health_consent_on_record_for': _gone,
      'sb-session': session,
      'locale': 'de',
    });
    final prefs = await SharedPreferences.getInstance();

    expect(await eraseAccountPrefs(_gone), isTrue);

    expect(prefs.getKeys(), {
      'settings_cache_universal_$_other',
      'foreign_row_cleanup',
      'parkrun_barcode_cache',
      'race_pending_results',
      'sb-session',
      'locale',
    });
    expect(prefs.getStringList('foreign_row_cleanup'), [_other]);
    expect(jsonDecode(prefs.getString('race_pending_results')!), [
      {'user_id': _other, 'n': 2},
    ]);
    expect(prefs.getString('sb-session'), session);
  });

  test('the maps noted as sent are kept by account, and go with it', () async {
    SharedPreferences.setMockInitialValues({});
    const maps = SentMapsStore();
    await maps.sent(_gone, 'a');
    await maps.sent(_gone, 'b');
    await maps.sent(_other, 'c');
    expect(await maps.sentBy(_gone), {'a', 'b'});
    await maps.settled(_gone, ['a', 'c']);
    expect(await maps.sentBy(_gone), {'b'});

    expect(await eraseAccountPrefs(_gone), isTrue);
    expect(await maps.sentBy(_gone), isEmpty);
    expect(await maps.sentBy(_other), {'c'});
  });

  test('both isolates keep which maps were sent', () {
    for (final path in ['lib/main.dart', 'lib/background_sync.dart']) {
      final src = File(path).readAsStringSync();
      final kept = src.indexOf('ApiClient.sentMaps = const SentMapsStore();');
      expect(kept, isNonNegative, reason: path);
      expect(kept, lessThan(src.indexOf('api = ApiClient();')), reason: path);
    }
  });

  test('waiting heart rate goes with its run', () async {
    await runs.saveImportedRuns([_run('belt')], heartRate: {
      'belt': Uint8List.fromList([1, 2, 3]),
    });
    expect(await erasure().eraseConfirmed(_gone), isTrue);
    expect(runs.hasImportedHeartRate, isFalse);
    expect(
        Directory('${runsDir().path}/import_heart_rate')
            .listSync(recursive: true)
            .whereType<File>(),
        isEmpty);
  });

  test('pulled runs are known for the account\'s without asking the server',
      () async {
    await runs.saveFromRemote(_run('pulled'));
    api.user = _other;
    await runs.saveManyFromRemote([_run('theirs')]);
    api.user = null;
    expect(runs.runs, isEmpty);
    expect(runs.summaries, isEmpty);
    expect(await runs.runById('pulled'), isNull);

    api.user = _gone;
    await open();
    expect([for (final r in runs.runs) r.id], ['pulled']);
    api.ownedFails = true;
    final e = erasure();
    await e.prepare(_gone);
    expect(await e.eraseConfirmed(_gone), isTrue);
    expect(runsLeft(), {'theirs'});
  });

  test('a run its watch delivers after the deletion is not the next account\'s',
      () async {
    Map<String, dynamic> recorded(String id, DateTime at) => {
          'id': id,
          'started_at': at.toUtc().toIso8601String(),
          'duration_s': 1500,
          'distance_m': 5000.0,
          'source': 'watch',
          'track': const <dynamic>[],
        };
    Iterable<Map> waiting() => [
          for (final f in Directory(
                  '${root.path}/documents/watch_ingest_queue')
              .listSync()
              .whereType<File>())
            if (f.path.endsWith('.json')) jsonDecode(f.readAsStringSync()) as Map,
        ];
    final before = DateTime.now().subtract(const Duration(hours: 2));
    final after = DateTime.now().add(const Duration(hours: 2));

    await watch.setLastKnownOwner(_gone);
    expect(await erasure().eraseConfirmed(_gone), isTrue);
    await open();

    expect(await watch.enqueue(recorded('late', before)), isTrue,
        reason: 'the watch lets go of its copy');
    expect(await watch.enqueue({'id': 'no-start'}), isTrue);
    expect(waiting(), isEmpty);

    await watch.enqueue(recorded('since', after));
    expect(waiting().single.containsKey('intended_owner_user_id'), isFalse);

    await watch.setLastKnownOwner(_other);
    expect(await watch.enqueue(recorded('late-too', before), owner: _other),
        isTrue,
        reason: 'still the deleted account\'s, whoever is signed in now');
    await watch.enqueue(recorded('of-other', after), owner: _other);
    expect([for (final f in waiting()) (f['payload'] as Map)['id']],
        unorderedEquals(['since', 'of-other']));
    for (final f in Directory('${root.path}/documents').listSync(recursive: true)) {
      if (f is File) expect(f.readAsStringSync(), isNot(contains(_gone)));
    }
  });

  test('a watch run recorded between the deletion and a resumed erasure is kept',
      () async {
    Map<String, dynamic> recorded(String id, Duration ago) => {
          'id': id,
          'started_at':
              DateTime.now().subtract(ago).toUtc().toIso8601String(),
        };
    await watch.setLastKnownOwner(_gone);
    markers.write(_gone);
    Directory('${root.path}/documents/account_erasure')
        .listSync()
        .whereType<File>()
        .single
        .setLastModifiedSync(
            DateTime.now().subtract(const Duration(hours: 2)));
    await erasure().resume();
    await watch.setLastKnownOwner(_other);

    await watch.enqueue(recorded('theirs', const Duration(hours: 3)),
        owner: _other);
    await watch.enqueue(recorded('since', const Duration(hours: 1)),
        owner: _other);
    final waiting = [
      for (final f in Directory('${root.path}/documents/watch_ingest_queue')
          .listSync()
          .whereType<File>())
        if (f.path.endsWith('.json')) jsonDecode(f.readAsStringSync()) as Map,
    ];
    expect((waiting.single['payload'] as Map)['id'], 'since');
    expect(waiting.single['intended_owner_user_id'], _other);
  });

  test('killed after the sign-out, the settings still go', () async {
    SharedPreferences.setMockInitialValues({
      'last_browse_fix': 'x',
      'locale': 'de',
    });
    markers.write(_gone);
    api.user = null;
    final ran = <String>[];
    AccountErasure e() => erasure(
          settings: {'settings': (_) async => ran.add('settings')},
          deviceWide: {'gym': (_) async => ran.add('gym')},
        );
    await e().resume();
    expect(ran, ['settings'],
        reason: 'gym rows may be from after the deletion; their files\' times say');
    expect(markers.any, isFalse);

    markers.write(_gone);
    api.user = _other;
    ran.clear();
    await e().resume();
    expect(ran, isEmpty);
  });

  test('killed after the sign-out, the ids sent to the watch still go',
      () async {
    await WatchSentRoutes.record(['3f2b8c1e-5a47-4d0b-9c36-1e7a2b9d4f10']);
    markers.write(_gone);
    api.user = null;
    const name = 'watch sent routes';
    final steps = settingsErasureSteps(api: api, settingsSync: null);
    await erasure(settings: {name: steps[name]!}).resume();
    expect(await WatchSentRoutes.load(), isEmpty);
    expect(markers.any, isFalse);
  });

  test('the map positions go whoever is signed in', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kLastBrowseFixKey, '{"lat":37.5}');
    await prefs.setString(kExploreViewKey, '37.5,-77.5,14');
    markers.write(_gone);
    api.user = _other;
    await erasure().resume();
    expect(prefs.getKeys(),
        isNot(anyOf(contains(kLastBrowseFixKey), contains(kExploreViewKey))));
    expect(markers.any, isFalse);
  });

  test('the share plugin\'s copies go, one shared since stays', () async {
    final dir = Directory('${root.path}/temp/share_plus')
      ..createSync(recursive: true);
    final old = File('${dir.path}/backup.zip')..createSync();
    final since = File('${dir.path}/new.zip')
      ..createSync()
      ..setLastModifiedSync(DateTime.now().add(const Duration(hours: 1)));
    expect(await erasure().eraseConfirmed(_gone), isTrue);
    expect(old.existsSync(), isFalse);
    expect(since.existsSync(), isTrue);
  });

  test('a pulled run keeps its owner when the index is rebuilt', () async {
    await runs.saveManyFromRemote([_run('pulled')]);
    final index = runsDir()
        .listSync()
        .whereType<File>()
        .singleWhere((f) => f.path.endsWith('index.json'));

    await runs.update(_run('pulled'));
    index.deleteSync();
    api.user = _other;
    await open();
    expect(runs.summaries, isEmpty);
    expect(runs.runs, isEmpty);
  });

  test('a store that never learned the owner does not strip it', () async {
    await pullUntagged('pulled');
    final stale = LocalRunStore();
    await stale.init(overrideDirectory: runsDir());
    await runs.claimOwned(_gone, {'pulled'});
    await stale.saveFromRemote(_run('b'));

    api.user = _other;
    await open();
    expect([for (final s in runs.summaries) s.id], ['b']);
  });

  test('a backup restored signed out after the erasure is not hidden',
      () async {
    await runs.saveFromRemote(_run('pulled'));
    expect(await erasure().eraseConfirmed(_gone), isTrue);
    await runs.save(_run('pulled'));
    expect([for (final s in runs.summaries) s.id], ['pulled']);
  });

  test('an erasure the app was closed in finds the checkpoint of a run still '
      'being recorded', () async {
    await runs.saveInProgress(_run('live', owner: _gone));
    markers.write(_gone, endedBy: DateTime(2026, 1, 1));
    api.user = _other;
    await AccountErasureMarkers.sweepAtLaunch();
    await open();
    expect(await runs.loadInProgress(), isNotNull,
        reason: 'written since the deletion, so the sweep by time leaves it');

    await erasure().resume();
    expect(await runs.loadInProgress(), isNull);
    expect(runs.isErased(_gone), isTrue);
    expect(runs.erasedRecordingLeft, isTrue);
    expect(markers.pending, isEmpty);
  });

  // decisions § 3524
  test('a checkpoint older than the deletion goes too, and is told of',
      () async {
    await runs.saveInProgress(_run('live', owner: _gone));
    markers.write(_gone);
    api.user = _other;
    await AccountErasureMarkers.sweepAtLaunch();
    await open();
    await erasure().resume();
    expect(await runs.loadInProgress(), isNull);
    expect(runs.erasedRecordingLeft, isTrue);
    expect(markers.pending, isEmpty);
  });

  test('another account\'s older checkpoint outlives a deletion', () async {
    await runs.saveInProgress(_run('live', owner: _other));
    markers.write(_gone);
    api.user = _other;
    await AccountErasureMarkers.sweepAtLaunch();
    await open();
    await erasure().resume();
    expect((await runs.loadInProgress())?.id, 'live');
    expect(runs.erasedRecordingLeft, isFalse);
  });

  test('nor does the erase in the app take it, only one that names nobody',
      () async {
    for (final (owner, left) in [(_other, true), (null, false)]) {
      await runs.clearInProgress();
      await runs.saveInProgress(_run('live', owner: owner));
      markers.write(_gone);
      api.user = _gone;
      await erasure(deviceWide: {
        'run in progress': (userId) =>
            wipeInProgressRecording(runs, userId: userId),
      }).eraseConfirmed(_gone);
      expect(File('${runsDir().path}/in_progress.json').existsSync(), left,
          reason: '$owner');
    }
  });

  test('a run set aside that names nobody goes too, another account\'s stays',
      () async {
    for (final owner in [_other, null]) {
      await runs.saveInProgress(_run('live', owner: owner));
      await runs.setInProgressAside();
    }
    markers.sweepDeviceWide(DateTime.now().add(const Duration(minutes: 1)));
    expect(runs.setAsideRecordings.map(checkpointOwner), [_other]);
  });

  test('a run set aside that cannot be read does not keep the checkpoint',
      () async {
    await runs.saveInProgress(_run('aside', owner: _gone));
    await runs.setInProgressAside();
    await runs.saveInProgress(_run('aside-2', owner: _gone));
    await runs.setInProgressAside();
    await runs.saveInProgress(_run('live', owner: _gone));
    final unread = runs.setAsideRecordings.first;
    Process.runSync('chmod', ['000', unread.path]);

    expect(await runs.eraseCheckpointOf(_gone), isFalse);
    expect(File('${runsDir().path}/in_progress.json').existsSync(), isFalse);
    expect(runs.setAsideRecordings.map((f) => f.path), [unread.path]);

    Process.runSync('chmod', ['600', unread.path]);
    expect(await runs.eraseCheckpointOf(_gone), isTrue);
    expect(runs.setAsideRecordings, isEmpty);
  });

  test('a checkpoint names its account by its last whole line', () {
    final file = File('${root.path}/checkpoint.json');
    String line(String owner) => jsonEncode({
          'h': {
            'id': 'live',
            'metadata': {'created_by_user_id': owner},
          },
          'w': <Object>[],
        });
    file.writeAsStringSync('${line(_other)}\n${line(_gone)}\n{"h":{"me');
    expect(checkpointOwner(file), _gone);
    file.writeAsStringSync('');
    expect(checkpointOwner(file), isNull);
  });

  test('the app builds the erasure at launch and both isolates heed it', () {
    final main = File('lib/main.dart').readAsStringSync();
    final register = main.indexOf('registerActiveAccountErasure(erasure);');
    final resume = main.indexOf('await erasure.resume();');
    expect(main.indexOf('AccountErasureMarkers.sweepAtLaunch()'),
        inExclusiveRange(0, main.indexOf('store.init()')));
    expect(register, isNonNegative);
    expect(resume, greaterThan(register));
    expect(main.indexOf('loadUnfinishedRecording(store)'), greaterThan(resume));

    final background = File('lib/background_sync.dart').readAsStringSync();
    expect(background, contains('if (erasures.any) return true;'));
    expect(background, contains('stopped: () => erasures.any'));
  });
}
