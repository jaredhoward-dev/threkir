import 'dart:async';
import 'dart:io' show Platform;

import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'push_token_debt.dart';

/// The device-led leg of the native-push channel (FCM / APNs). Registers this
/// device's push token on sign-in, re-registers on rotation, and forgets it on
/// sign-out so the next account on the device doesn't inherit pushes. The
/// server leg (the Go worker's `native_push` consumer) fans notifications out
/// over the registered tokens.
///
/// L4 auxiliary effect (decisions §… layered resilience): every platform-
/// channel call is wrapped so a push-init failure can NEVER break sign-in or
/// any core flow. When Firebase isn't configured on the device (no
/// `google-services.json` / `GoogleService-Info.plist`), [attach] is a
/// best-effort no-op — the app compiles + runs in dev without the operator's
/// Firebase artifacts (the credential gate; the artifacts are a deploy-time
/// checklist item, not a code dependency).
///
/// The actual `firebase_messaging` calls live behind the [PushMessaging] seam
/// so the bridge logic is unit-testable with a fake and so the production impl
/// can degrade to a no-op when Firebase isn't initialisable on this build.

/// The notification a tap opened, surfaced so the host can route the deep link.
class PushOpenedMessage {
  const PushOpenedMessage({this.url});

  /// The `url` data key the worker stamps (`pathForKind`) — the in-app target
  /// to route to. Null when the message carried no deep link.
  final String? url;
}

/// Transport-agnostic seam over `firebase_messaging`. The production impl wraps
/// the plugin; tests substitute a fake. Every method is best-effort — an impl
/// that can't reach Firebase returns the inert value (false / null / a
/// never-firing stream) rather than throwing.
abstract class PushMessaging {
  /// Whether Firebase is initialised + messaging is usable on this device.
  /// False → the bridge no-ops (dev without `google-services.json`).
  bool get isAvailable;

  /// Request the OS notification permission (Android 13+ runtime
  /// POST_NOTIFICATIONS, iOS APNs prompt). Returns whether it's granted.
  Future<bool> requestPermission();

  /// The current FCM registration token, or null when unavailable.
  Future<String?> getToken();

  /// Fires the new token whenever the platform rotates it.
  Stream<String> get onTokenRefresh;

  /// Fires when the user taps a notification while the app is already alive
  /// (background → foreground). Carries the deep-link target.
  ///
  /// It does NOT replay the tap that LAUNCHED a terminated app — the platform
  /// delivers that one exactly once, through [getInitialMessage].
  Stream<PushOpenedMessage> get onMessageOpenedApp;

  /// The notification tap that cold-started the app, or null when the launch
  /// came from anywhere else. Consumed once by the platform, so it must be
  /// read at attach time or the deep link is gone.
  Future<PushOpenedMessage?> getInitialMessage();

  /// Delete the platform token (sign-out) so the device stops receiving pushes
  /// for the previous account. False when it is still there.
  Future<bool> deleteToken();

  /// Fires when a message arrives while the app is on screen. Neither platform
  /// shows one then, and nor does the app.
  Stream<void> get onForegroundMessage;
}

/// Wires device-token registration to auth state + a [PushMessaging] seam.
///
/// Call [attach] once after `Supabase.initialize` in `main.dart`, passing the
/// production [PushMessaging] impl (or a fake in tests) and the [ApiClient].
/// [onOpenNotification] receives a tap's deep link so the host can route it
/// through the existing in-app notification-target routing.
class PushMessagingBridge {
  PushMessagingBridge({
    required PushMessaging messaging,
    required ApiClient api,
    void Function(PushOpenedMessage)? onOpenNotification,
    String? appVersion,
    Stream<void> Function()? reconnects,
  })  : _reconnects = reconnects,
        _messaging = messaging,
        _api = api,
        _onOpenNotification = onOpenNotification,
        _appVersion = appVersion;

  /// The attached bridge, so a settings toggle can mirror the
  /// `push_notifications` choice down to this device's opt-in flag without
  /// threading the instance through every screen. Null until [attach] runs (or
  /// when push is unavailable). Best-effort — callers null-check.
  static PushMessagingBridge? instance;

  final PushMessaging _messaging;
  final ApiClient _api;
  final void Function(PushOpenedMessage)? _onOpenNotification;
  final String? _appVersion;
  final Stream<void> Function()? _reconnects;

  StreamSubscription<AuthState>? _authSub;
  StreamSubscription<String>? _refreshSub;
  StreamSubscription<PushOpenedMessage>? _openedSub;
  StreamSubscription<void>? _foregroundSub;
  StreamSubscription<void>? _reconnectSub;

  /// The token registered for the currently signed-in user, so sign-out can
  /// forget exactly it. Null when nothing is registered.
  String? _currentToken;

  @visibleForTesting
  String? get currentToken => _currentToken;

  /// A registration was wanted and has not been made: no connection, or no
  /// token yet. Tried again on the next reconnect.
  bool _unregistered = false;

  void Function()? _stopHearingDeletions;

  void attach() {
    instance = this;
    // Gate the whole bridge on Firebase being usable — a build without the
    // operator's Firebase config files runs as a complete no-op.
    if (!_messaging.isAvailable) {
      debugPrint('PushMessagingBridge: messaging unavailable; no-op');
      return;
    }

    // Idempotent — a re-attach (reconnect) must not leak prior subscriptions.
    _authSub?.cancel();
    _refreshSub?.cancel();
    _openedSub?.cancel();
    _foregroundSub?.cancel();
    _reconnectSub?.cancel();
    _stopHearingDeletions?.call();

    // The token the background task deleted may be the one just registered
    // here, and the platform does not say so.
    _stopHearingDeletions = PushTokenDebt.onBackgroundDeletion(() {
      _inTurn(() async {
        if (_api.userId != null) await _register();
      });
    });

    // Re-register on platform token rotation.
    _refreshSub = _messaging.onTokenRefresh.listen((token) {
      _inTurn(() => _register(token));
    });

    // Asked before the retry below can settle it: the tap that opened the app
    // came first.
    final owedAtLaunch = PushTokenDebt.owed();

    // A token an offline sign-out left behind: now, on every reconnect, and
    // when a message proves both that it still works and that there is a
    // connection.
    unawaited(_retryOwed());
    void retry(void _) => unawaited(_retryOwed());
    void failed(Object e) =>
        debugPrint('PushMessagingBridge: retry stream error: $e');
    // A message proves the registered token still works; a reconnect does not.
    _reconnectSub = _reconnects?.call().listen(
        (_) => unawaited(_retryOwed(tokenUnproven: true)),
        onError: failed);
    _foregroundSub =
        _messaging.onForegroundMessage.listen(retry, onError: failed);

    // Route a tap's deep link through the host.
    _openedSub = _messaging.onMessageOpenedApp.listen(_route);

    // The tap that cold-started the app never arrives on that stream — the
    // platform holds it as the launch message and hands it over exactly once.
    // Without this, every push tapped from a terminated app opens the
    // dashboard and discards the target.
    _messaging.getInitialMessage().then((msg) async {
      if (msg != null && !await owedAtLaunch) await _route(msg);
    }).catchError((Object e) {
      debugPrint('PushMessagingBridge: getInitialMessage failed: $e');
    });

    // Token registration is auxiliary to the routing above and depends on
    // Supabase being initialised; a throw here must not take the tap handler
    // (or startup) with it.
    try {
      final auth = Supabase.instance.client.auth;

      // Handle the already-signed-in case (app launched while a session
      // exists).
      if (auth.currentSession != null) {
        _onSignedIn();
      }

      _authSub = auth.onAuthStateChange.listen((state) {
        switch (state.event) {
          case AuthChangeEvent.signedIn:
          case AuthChangeEvent.tokenRefreshed:
            _onSignedIn();
          case AuthChangeEvent.signedOut:
            handleSignedOut();
          default:
            break;
        }
      }, onError: (Object e) {
        // A refused auth deep link arrives here as an error; the app
        // root shows it, and token registration carries on.
        debugPrint('PushMessagingBridge: auth stream error: $e');
      });
    } catch (e) {
      debugPrint('PushMessagingBridge: auth wiring failed; '
          'token registration disabled: $e');
    }
  }

  Future<void> _route(PushOpenedMessage msg) async {
    // Nobody is registered while a deletion is owed, so this was sent to the
    // account that signed out.
    if (await PushTokenDebt.owed()) return;
    try {
      _onOpenNotification?.call(msg);
    } catch (e) {
      debugPrint('PushMessagingBridge: open-notification routing failed: $e');
    }
  }

  void detach() {
    _authSub?.cancel();
    _authSub = null;
    _refreshSub?.cancel();
    _refreshSub = null;
    _openedSub?.cancel();
    _openedSub = null;
    _foregroundSub?.cancel();
    _foregroundSub = null;
    _reconnectSub?.cancel();
    _reconnectSub = null;
    _stopHearingDeletions?.call();
    _stopHearingDeletions = null;
  }

  /// One at a time: a registration never overtakes the deletion of the token
  /// the last account left.
  Future<void> _turn = Future.value();
  Future<void> _inTurn(Future<void> Function() step) =>
      _turn = _turn.then((_) => step()).catchError((Object e) {
        debugPrint('PushMessagingBridge: $e');
      });

  Future<void> _onSignedIn() async {
    try {
      // Best-effort permission ask — registration proceeds even if declined so
      // a later in-OS grant delivers without re-running this flow; the
      // is_notifications_enabled flag + the worker pref gate are the real
      // controls. A declined prompt simply means the OS won't display.
      await _messaging.requestPermission();
    } catch (e) {
      debugPrint('PushMessagingBridge: permission not asked: $e');
    }
    await _inTurn(_register);
  }

  /// Register [offered], or the platform's current token. While the last
  /// account's token is still to be deleted nothing is registered: it would
  /// hand that token to this account and leave the other's messages coming.
  Future<void> _register([String? offered]) async {
    _unregistered = true;
    final owed = await PushTokenDebt.owed();
    if (owed && !await PushTokenDebt.settle(_messaging.deleteToken)) return;
    final token = owed || offered == null
        ? await _messaging.getToken().timeout(_callTimeout)
        : offered;
    if (token == null || token.isEmpty) {
      debugPrint('PushMessagingBridge: no FCM token available');
      return;
    }
    await _registerToken(token);
  }

  static const _callTimeout = Duration(seconds: 20);

  Future<void> _registerToken(String token) async {
    try {
      await _api
          .registerDeviceToken(
            platform: Platform.isIOS ? 'ios' : 'android',
            token: token,
            appVersion: _appVersion,
            locale: _deviceLocaleTag(),
          )
          .timeout(_callTimeout);
      _currentToken = token;
      _unregistered = false;
    } catch (e) {
      debugPrint('PushMessagingBridge: registerDeviceToken failed: $e');
    }
  }

  /// Delete the last account's token if that is still owed, and register the
  /// one who has signed in since, or whose registration failed.
  Future<void> _retryOwed({bool tokenUnproven = false}) => _inTurn(() async {
        final owed = await PushTokenDebt.owed();
        if (!owed && !_unregistered) {
          if (tokenUnproven) await _replaceDeletedToken();
          return;
        }
        if (_api.userId != null) return _register();
        if (owed) await PushTokenDebt.settle(_messaging.deleteToken);
      });

  /// A deletion the background task began can land after that task's isolate
  /// has ended, with nothing left to say so (decisions § 3540). The platform
  /// then holds another token than the one registered here, which no message
  /// will ever reach.
  Future<void> _replaceDeletedToken() async {
    final registered = _currentToken;
    if (registered == null || _api.userId == null) return;
    final token = await _messaging.getToken().timeout(_callTimeout);
    if (token == null || token.isEmpty || token == registered) return;
    await _registerToken(token);
  }

  @visibleForTesting
  Future<void> handleSignedOut() async {
    // Noted before anything can fail or the app be closed: with no connection
    // the token stays, and so do the departing account's messages.
    final noted = PushTokenDebt.owe();
    await _inTurn(() async {
      await noted;
      final token = _currentToken;
      _currentToken = null;
      _unregistered = false;
      await PushTokenDebt.settle(_messaging.deleteToken);
      if (token == null) return;
      // Needs a session, which is usually over by now; the worker drops a row
      // whose token the platform no longer knows.
      await _api.removeDeviceToken(token).timeout(_callTimeout);
    });
  }

  /// Mirror the user's `push_notifications` choice down to this device's
  /// per-device opt-in flag, so the worker's fan-out filter
  /// (`is_notifications_enabled`) matches what the user toggled. Best-effort.
  Future<void> setNotificationsEnabled(bool enabled) async {
    final token = _currentToken;
    if (token == null) return;
    try {
      await _api.setDeviceNotificationsEnabled(token: token, enabled: enabled);
    } catch (e) {
      debugPrint('PushMessagingBridge: setNotificationsEnabled failed: $e');
    }
  }

  String _deviceLocaleTag() {
    try {
      return Platform.localeName;
    } catch (_) {
      return 'en';
    }
  }
}
