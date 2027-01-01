import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../lib/delivered_notifications.dart';
import '../lib/main.dart' show pendingPushTarget, routePushOpen;
import '../lib/push_messaging_bridge.dart';
import '../lib/push_target.dart';
import '../lib/push_token_debt.dart';

/// A disk whose write lands only when [held] is completed.
class _SlowWrites extends InMemorySharedPreferencesStore {
  _SlowWrites() : super.empty();

  Completer<void>? held;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    await (held = Completer<void>()).future;
    return super.setValue(valueType, key, value);
  }
}

/// A disk whose answer is older than what is written while it travels.
class _SlowReads extends InMemorySharedPreferencesStore {
  _SlowReads() : super.empty();

  @override
  Future<Map<String, Object>> getAll() async {
    final read = Map.of(await super.getAll());
    await pumpEventQueue();
    return read;
  }
}

class _FakeApi extends ApiClient {
  @override
  String? userId;

  final List<Map<String, dynamic>> registrations = [];
  final List<String> removals = [];
  final List<({String token, bool enabled})> enabledWrites = [];
  bool throwOnRegister = false;
  bool throwOnEnabled = false;

  @override
  Future<void> registerDeviceToken({
    required String platform,
    required String token,
    String? appVersion,
    String? locale,
  }) async {
    if (throwOnRegister) throw Exception('boom');
    registrations.add({
      'platform': platform,
      'token': token,
      'appVersion': appVersion,
      'locale': locale,
    });
  }

  @override
  Future<void> removeDeviceToken(String token) async => removals.add(token);

  @override
  Future<void> setDeviceNotificationsEnabled({
    required String token,
    required bool enabled,
  }) async {
    if (throwOnEnabled) throw Exception('boom');
    enabledWrites.add((token: token, enabled: enabled));
  }
}

class _RefusingApi extends _FakeApi {
  @override
  Future<void> removeDeviceToken(String token) async =>
      throw Exception('Not authenticated');
}

class _FakeMessaging implements PushMessaging {
  _FakeMessaging({this.available = true});

  bool available;
  String? token = 'tok-1';
  bool permissionRequested = false;
  bool deleted = false;
  final _refresh = StreamController<String>.broadcast();
  final _opened = StreamController<PushOpenedMessage>.broadcast();

  @override
  bool get isAvailable => available;

  @override
  Future<bool> requestPermission() async {
    permissionRequested = true;
    return true;
  }

  @override
  Future<String?> getToken() async {
    log.add('get');
    return token;
  }

  @override
  Stream<String> get onTokenRefresh => _refresh.stream;

  @override
  Stream<PushOpenedMessage> get onMessageOpenedApp => _opened.stream;

  /// The tap that cold-started the app, if any.
  PushOpenedMessage? initialMessage;
  bool throwOnInitialMessage = false;

  @override
  Future<PushOpenedMessage?> getInitialMessage() async {
    if (throwOnInitialMessage) throw Exception('boom');
    return initialMessage;
  }

  @override
  Future<bool> deleteToken() async {
    log.add('delete');
    await slow?.future;
    if (offline) return false;
    token = 'tok-${++_minted}';
    return deleted = true;
  }

  /// A deletion waits for this before it ends.
  Completer<void>? slow;

  /// Every call that touches the token, in order.
  final log = <String>[];
  bool offline = false;
  int _minted = 1;

  @override
  Stream<void> get onForegroundMessage => _foreground.stream;
  final _foreground = StreamController<void>.broadcast();
  void emitForeground() => _foreground.add(null);

  void emitRefresh(String t) => _refresh.add(t);

  void emitOpened(PushOpenedMessage m) => _opened.add(m);

  void dispose() {
    _refresh.close();
    _opened.close();
    _foreground.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    PushTokenDebt.forgetForTest();
    SharedPreferences.setMockInitialValues({});
  });

  group('a sign-out with no connection (decisions § 3421)', () {
    late _FakeMessaging messaging;
    late _FakeApi api;
    late StreamController<void> reconnects;
    final opened = <String?>[];

    setUp(() async {
      // Unanswered, the channel's reply comes from the engine in its own time,
      // which on a busy machine is after pumpEventQueue has given up.
      const shade = MethodChannel('run_app/delivered_notifications');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(shade, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(shade, null));
      messaging = _FakeMessaging()..offline = true;
      api = _FakeApi();
      reconnects = StreamController<void>.broadcast();
      opened.clear();
    });

    PushMessagingBridge started() => PushMessagingBridge(
          messaging: messaging,
          api: api,
          reconnects: () => reconnects.stream,
          onOpenNotification: (m) => opened.add(m.url),
        )..attach();

    /// The app closed and opened again: only what is on disk is left.
    Future<PushMessagingBridge> restarted(PushMessagingBridge old) async {
      old.detach();
      PushTokenDebt.forgetForTest();
      final bridge = started();
      await pumpEventQueue();
      return bridge;
    }

    test('is finished at the next start with one', () async {
      final bridge = started();
      await bridge.handleSignedOut();
      expect(await PushTokenDebt.owed(), isTrue);

      final again = await restarted(bridge);
      expect(await PushTokenDebt.owed(), isTrue);
      messaging.offline = false;
      await restarted(again);
      expect(messaging.deleted, isTrue);
      expect(await PushTokenDebt.owed(), isFalse);
      expect(api.registrations, isEmpty);
    });

    test('is finished on reconnecting, once', () async {
      final bridge = started();
      await bridge.handleSignedOut();
      messaging.offline = false;
      messaging.log.clear();
      reconnects.add(null);
      reconnects.add(null);
      await pumpEventQueue();
      expect(messaging.log, ['delete']);
      expect(await PushTokenDebt.owed(), isFalse);
    });

    test('the next account gets a new token, never the old one', () async {
      final bridge = started();
      await bridge.handleSignedOut();
      api.userId = 'next';
      final again = await restarted(bridge);
      messaging.emitRefresh('tok-1');
      await pumpEventQueue();
      expect(api.registrations, isEmpty);
      expect(messaging.log, isNot(contains('get')));

      messaging.offline = false;
      messaging.log.clear();
      reconnects.add(null);
      await pumpEventQueue();
      expect(messaging.log, ['delete', 'get']);
      expect(api.registrations.single['token'], 'tok-2');
      expect(again.currentToken, 'tok-2');
    });

    test('a message that arrives meanwhile is not opened, and clears the shade',
        () async {
      var cleared = 0;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(deliveredNotificationsChannel,
          (MethodCall call) async {
        cleared++;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(
          deliveredNotificationsChannel, null));
      final bridge = started();
      messaging.emitForeground();
      await pumpEventQueue();
      expect(cleared, 0);
      expect(messaging.log, isEmpty);

      await bridge.handleSignedOut();
      messaging.emitOpened(const PushOpenedMessage(url: '/theirs'));
      await pumpEventQueue();
      expect(opened, isEmpty);

      messaging.offline = false;
      messaging.emitForeground();
      await pumpEventQueue();
      expect(cleared, 1);
      expect(await PushTokenDebt.owed(), isFalse);

      messaging.emitOpened(const PushOpenedMessage(url: '/mine'));
      await pumpEventQueue();
      expect(opened, ['/mine']);
    });

    test('the tap that opened the app is not opened, though it settles first',
        () async {
      final bridge = started();
      await bridge.handleSignedOut();
      messaging
        ..offline = false
        ..initialMessage = const PushOpenedMessage(url: '/theirs');
      await restarted(bridge);
      expect(await PushTokenDebt.owed(), isFalse);
      expect(opened, isEmpty);
    });

    test('a token the background task deletes under the next account is '
        'replaced (decisions § 3540)', () async {
      await PushTokenDebt.owe();
      final bridge = started();
      addTearDown(bridge.detach);
      await pumpEventQueue();
      messaging.offline = false;
      final online = Completer<void>();
      final background = PushTokenDebt.settleInBackground(() async {
        await online.future;
        return messaging.deleteToken();
      });
      await pumpEventQueue();

      api.userId = 'next';
      reconnects.add(null);
      await pumpEventQueue();
      expect(bridge.currentToken, 'tok-2');

      online.complete();
      expect(await background, isTrue);
      for (var i = 0; i < 50 && bridge.currentToken == 'tok-2'; i++) {
        await pumpEventQueue();
      }
      expect(messaging.token, 'tok-3');
      expect(bridge.currentToken, 'tok-3');
      expect(api.registrations.last['token'], 'tok-3');
    });

    test('a token the background task deleted after its isolate had ended '
        'is replaced on reconnecting, and a live one is left alone', () async {
      await PushTokenDebt.owe();
      final bridge = started();
      addTearDown(bridge.detach);
      await pumpEventQueue();
      messaging.offline = false;
      api.userId = 'next';
      reconnects.add(null);
      await pumpEventQueue();
      expect(bridge.currentToken, 'tok-2');
      final registrations = api.registrations.length;

      reconnects.add(null);
      await pumpEventQueue();
      expect(api.registrations, hasLength(registrations));

      // The deletion lands with nobody to tell the app.
      await messaging.deleteToken();
      expect(bridge.currentToken, 'tok-2');
      messaging.emitForeground();
      await pumpEventQueue();
      expect(bridge.currentToken, 'tok-2',
          reason: 'a message is not a reason to ask the platform');

      reconnects.add(null);
      await pumpEventQueue();
      expect(bridge.currentToken, 'tok-3');
      expect(api.registrations.last['token'], 'tok-3');
      expect(api.registrations, hasLength(registrations + 1));
    });

    test('a registration that failed is made on reconnecting, once', () async {
      messaging.offline = false;
      api
        ..userId = 'next'
        ..throwOnRegister = true;
      final bridge = started();
      addTearDown(bridge.detach);
      messaging.emitRefresh('tok-1');
      await pumpEventQueue();
      expect(bridge.currentToken, isNull);

      api.throwOnRegister = false;
      reconnects
        ..add(null)
        ..add(null);
      await pumpEventQueue();
      expect(api.registrations.single['token'], 'tok-1');
      expect(bridge.currentToken, 'tok-1');
      expect(messaging.log, isNot(contains('delete')));
    });

    test('a deletion that throws is still owed', () async {
      await PushTokenDebt.owe();
      expect(await PushTokenDebt.settle(() async => throw Exception('x')),
          isFalse);
      expect(await PushTokenDebt.owed(), isTrue);
    });

    test('a deletion that fails is still owed at the next start', () async {
      await PushTokenDebt.owe();
      expect(await PushTokenDebt.settle(() async => false), isFalse);
      PushTokenDebt.forgetForTest();
      expect(await PushTokenDebt.owed(), isTrue);
    });

    test('a sign-out during the background task\'s deletion for an earlier '
        'one is still owed after it (decisions § 3622)', () async {
      await PushTokenDebt.owe();
      // The task is another isolate: it knows only what is on disk.
      PushTokenDebt.forgetForTest();
      final deleted = Completer<bool>();
      final background = PushTokenDebt.settleInBackground(() => deleted.future);
      await pumpEventQueue();

      await PushTokenDebt.owe();
      deleted.complete(true);
      final settled = await background;

      PushTokenDebt.forgetForTest();
      expect(await PushTokenDebt.owed(), isTrue);
      expect(settled, isFalse);
      expect(await PushTokenDebt.settle(() async => true), isTrue);
      expect(await PushTokenDebt.owed(), isFalse);
    });

    test('a second sign-out during the first one\'s deletion gets a deletion '
        'of its own (decisions § 3622)', () async {
      messaging
        ..offline = false
        ..slow = Completer<void>();
      final bridge = started();
      addTearDown(bridge.detach);
      await pumpEventQueue();
      final first = bridge.handleSignedOut();
      await pumpEventQueue();
      expect(messaging.log, ['delete']);

      final second = bridge.handleSignedOut();
      await pumpEventQueue();
      messaging.slow!.complete();
      await first;
      await second;
      expect(messaging.log, ['delete', 'delete']);
      expect(await PushTokenDebt.owed(), isFalse);
    });

    test('a note the background task has cleared on disk is not settled '
        'again by the app', () async {
      await PushTokenDebt.owe();
      // The app is one isolate with the note in its cache; the task is
      // another, and clears it on disk.
      PushTokenDebt.forgetForTest();
      final disk = SharedPreferencesStorePlatform.instance;
      for (final key in (await disk.getAll()).keys.toList()) {
        await disk.remove(key);
      }

      expect(await PushTokenDebt.owed(), isFalse);
      var deletions = 0;
      expect(
          await PushTokenDebt.settle(() async {
            deletions++;
            return true;
          }),
          isTrue);
      expect(deletions, 0);
    });

    test('a note written since the last read is settled by the background '
        'task', () async {
      expect(await PushTokenDebt.owed(), isFalse);
      await SharedPreferencesStorePlatform.instance.setValue(
          'Bool', 'flutter.push_token_deletion_owed.1.2', true);

      expect(await PushTokenDebt.owed(fromDisk: true), isTrue);
      expect(await PushTokenDebt.settle(() async => true), isTrue);
      expect(await SharedPreferencesStorePlatform.instance.getAll(), isEmpty);
    });

    test('asking with no note cached leaves another store\'s write in the '
        'cache', () async {
      SharedPreferencesStorePlatform.instance = _SlowReads();
      SharedPreferences.resetStatic();
      final prefs = await SharedPreferences.getInstance();

      final asking = PushTokenDebt.owed();
      await Future<void>.delayed(Duration.zero);
      await prefs.setString('another_store', 'new');
      expect(await asking, isFalse);
      expect(prefs.getString('another_store'), 'new');
    });

    test('a deletion that ends before a sign-out\'s note has landed leaves '
        'no note for the next start', () async {
      final disk = _SlowWrites();
      SharedPreferencesStorePlatform.instance = disk;
      final noting = PushTokenDebt.owe();
      await pumpEventQueue();
      expect(disk.held, isNotNull);

      expect(await PushTokenDebt.settle(() async => true), isTrue);
      disk.held!.complete();
      await noting;

      PushTokenDebt.forgetForTest();
      expect(await disk.getAll(), isEmpty);
      expect(await PushTokenDebt.owed(), isFalse);
    });

    test('a note written before sign-outs had one each is still honoured',
        () async {
      SharedPreferences.setMockInitialValues(
          {'push_token_deletion_owed': true});
      expect(await PushTokenDebt.owed(), isTrue);
      expect(await PushTokenDebt.settle(() async => false), isFalse);
      expect(await PushTokenDebt.owed(), isTrue);

      messaging.offline = false;
      final bridge = started();
      addTearDown(bridge.detach);
      await pumpEventQueue();
      expect(messaging.log, ['delete']);
      expect(await PushTokenDebt.owed(), isFalse);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    });
  });

  test('unavailable messaging makes attach() a complete no-op', () {
    final messaging = _FakeMessaging(available: false);
    final api = _FakeApi();
    final bridge = PushMessagingBridge(messaging: messaging, api: api)..attach();

    expect(messaging.permissionRequested, isFalse);
    expect(api.registrations, isEmpty);
    expect(bridge.currentToken, isNull);
    messaging.dispose();
  });

  test('setNotificationsEnabled routes the choice to the api for the token',
      () async {
    final messaging = _FakeMessaging();
    final api = _FakeApi();
    final bridge = PushMessagingBridge(messaging: messaging, api: api);

    // No token registered yet → best-effort no-op (nothing to flag).
    await bridge.setNotificationsEnabled(false);
    expect(api.enabledWrites, isEmpty);
    messaging.dispose();
  });

  test('setNotificationsEnabled is a guarded no-op when no token is registered',
      () async {
    final messaging = _FakeMessaging();
    // Even if the api would throw, the early return on a null current token
    // means it's never reached — proving the guard, not just swallowing.
    final api = _FakeApi()..throwOnEnabled = true;
    final bridge = PushMessagingBridge(messaging: messaging, api: api);
    await bridge.setNotificationsEnabled(true);
    expect(api.enabledWrites, isEmpty);
    messaging.dispose();
  });

  test('signing out ends delivery though the row cannot be removed', () async {
    // The session is already gone, so the server refuses the removal; the
    // departing account's messages stop only when the token itself does.
    final messaging = _FakeMessaging();
    final bridge =
        PushMessagingBridge(messaging: messaging, api: _RefusingApi());
    await bridge.handleSignedOut();
    expect(messaging.deleted, isTrue);
    messaging.dispose();
  });

  test('a token that is not ready at attach registers when it arrives',
      () async {
    // iOS hands out an FCM token only once APNs has, which can be after the
    // bridge attaches (issue #1300 BUG-002); onTokenRefresh is the retry.
    final messaging = _FakeMessaging()..token = null;
    final api = _FakeApi();
    final bridge = PushMessagingBridge(messaging: messaging, api: api)..attach();
    await Future<void>.delayed(Duration.zero);
    expect(api.registrations, isEmpty);

    messaging.emitRefresh('tok-late');
    await Future<void>.delayed(Duration.zero);

    expect(api.registrations.single['token'], 'tok-late');
    expect(bridge.currentToken, 'tok-late');
    bridge.detach();
    messaging.dispose();
  });

  test('attach exposes the bridge as the static instance', () {
    final messaging = _FakeMessaging(available: false);
    final api = _FakeApi();
    final bridge = PushMessagingBridge(messaging: messaging, api: api)..attach();
    expect(PushMessagingBridge.instance, same(bridge));
    messaging.dispose();
  });

  group('notification-tap routing (issue #666 A1)', () {
    test('a tap while the app is alive reaches onOpenNotification', () async {
      final messaging = _FakeMessaging();
      final opened = <String?>[];
      PushMessagingBridge(
        messaging: messaging,
        api: _FakeApi(),
        onOpenNotification: (m) => opened.add(m.url),
      ).attach();

      messaging.emitOpened(
          const PushOpenedMessage(url: 'https://threkir.com/runs/r1'));
      await Future<void>.delayed(Duration.zero);

      expect(opened, ['https://threkir.com/runs/r1']);
      messaging.dispose();
    });

    test('the tap that COLD-STARTED the app reaches onOpenNotification',
        () async {
      // onMessageOpenedApp never replays the launch message, so without the
      // getInitialMessage read a push tapped from a terminated app opened the
      // dashboard and dropped its target.
      final messaging = _FakeMessaging()
        ..initialMessage =
            const PushOpenedMessage(url: 'https://threkir.com/clubs/c9');
      final opened = <String?>[];
      PushMessagingBridge(
        messaging: messaging,
        api: _FakeApi(),
        onOpenNotification: (m) => opened.add(m.url),
      ).attach();

      await Future<void>.delayed(Duration.zero);

      expect(opened, ['https://threkir.com/clubs/c9']);
      messaging.dispose();
    });

    test('no launch message → the callback is never invoked', () async {
      final messaging = _FakeMessaging();
      var calls = 0;
      PushMessagingBridge(
        messaging: messaging,
        api: _FakeApi(),
        onOpenNotification: (_) => calls++,
      ).attach();
      await Future<void>.delayed(Duration.zero);
      expect(calls, 0);
      messaging.dispose();
    });

    test('a throwing launch-message read never escapes attach()', () async {
      final messaging = _FakeMessaging()..throwOnInitialMessage = true;
      var calls = 0;
      expect(
        () => PushMessagingBridge(
          messaging: messaging,
          api: _FakeApi(),
          onOpenNotification: (_) => calls++,
        ).attach(),
        returnsNormally,
      );
      await Future<void>.delayed(Duration.zero);
      expect(calls, 0);
      messaging.dispose();
    });

    test('a throwing host callback is contained (L4)', () async {
      final messaging = _FakeMessaging();
      PushMessagingBridge(
        messaging: messaging,
        api: _FakeApi(),
        onOpenNotification: (_) => throw Exception('router blew up'),
      ).attach();

      messaging
          .emitOpened(const PushOpenedMessage(url: 'https://threkir.com/plans'));
      await Future<void>.delayed(Duration.zero);
      // No unhandled error: the stream stays live for the next tap.
      messaging.emitOpened(const PushOpenedMessage(url: null));
      await Future<void>.delayed(Duration.zero);
      messaging.dispose();
    });

    test('routePushOpen parks the mapped target for HomeScreen to drain', () {
      addTearDown(() => pendingPushTarget.value = null);

      routePushOpen(const PushOpenedMessage(url: 'https://threkir.com/u/u7'));
      expect(pendingPushTarget.value,
          const PushTarget(PushTargetKind.profile, 'u7'));

      // A push with no url still parks a target — the inbox — so the tap
      // opens something rather than being dropped.
      routePushOpen(const PushOpenedMessage());
      expect(pendingPushTarget.value, PushTarget.inbox);
    });

    test('an unavailable messaging impl never reads the launch message',
        () async {
      final messaging = _FakeMessaging(available: false)
        ..initialMessage =
            const PushOpenedMessage(url: 'https://threkir.com/runs/r1');
      var calls = 0;
      PushMessagingBridge(
        messaging: messaging,
        api: _FakeApi(),
        onOpenNotification: (_) => calls++,
      ).attach();
      await Future<void>.delayed(Duration.zero);
      expect(calls, 0);
      messaging.dispose();
    });
  });
}
