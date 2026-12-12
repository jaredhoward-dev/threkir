import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

/// Re-reads a page that is showing the phone's saved copy (issue #1584) once
/// each time signal comes back and each time the app returns to the
/// foreground, so the copy is replaced by fresh data without the reader
/// pressing Refresh.
///
/// "Signal comes back" is a change from no network to some network. The
/// baseline is read with [checkConnectivity] when listening starts, not
/// taken from the stream: the plugin sends the current state only to the
/// first listener of its shared channel, and `SyncService` already holds
/// that for the app's lifetime, so this listener's first event is a real
/// change. A page opened on a connected but useless network (a timeout, a
/// captive portal) is therefore not re-read straight away; resume covers
/// that case. If the check fails, the first event becomes the baseline.
///
/// Auxiliary (L4): a stream that fails to open or errors, or a read that
/// throws, is logged and the page keeps its copy. One read at a time; a
/// trigger while one is out is dropped, so a flapping connection cannot
/// stack reads.
class SavedCopyRefresher {
  SavedCopyRefresher(this._read);

  /// Where connectivity changes come from. Settable so a widget test can
  /// drive them.
  static Stream<List<ConnectivityResult>> Function() connectivity =
      () => Connectivity().onConnectivityChanged;

  /// Where the state at start comes from. Settable so a test can pin it.
  static Future<List<ConnectivityResult>> Function() checkConnectivity =
      () => Connectivity().checkConnectivity();

  final Future<void> Function() _read;
  StreamSubscription<List<ConnectivityResult>>? _sub;
  AppLifecycleListener? _lifecycle;
  bool? _online;
  bool _reading = false;
  bool _disposed = false;
  bool _started = false;

  /// Begins listening. Calling it again, or after [dispose], does nothing.
  void start() {
    if (_started || _disposed) return;
    _started = true;
    try {
      _sub = connectivity().listen(
        _onConnectivity,
        onError: (Object e) =>
            debugPrint('saved copy refresher: connectivity error: $e'),
      );
    } catch (e) {
      debugPrint('saved copy refresher: connectivity unavailable: $e');
    }
    unawaited(_seedBaseline());
    try {
      _lifecycle = AppLifecycleListener(onResume: () => unawaited(_fire()));
    } catch (e) {
      debugPrint('saved copy refresher: lifecycle unavailable: $e');
    }
  }

  Future<void> _seedBaseline() async {
    try {
      final results = await checkConnectivity();
      // An event that landed while the check was out is newer; keep it.
      _online ??= _isOnline(results);
    } catch (e) {
      debugPrint('saved copy refresher: connectivity check failed: $e');
    }
  }

  static bool _isOnline(List<ConnectivityResult> results) =>
      results.any((r) => r != ConnectivityResult.none);

  void _onConnectivity(List<ConnectivityResult> results) {
    final online = _isOnline(results);
    final was = _online;
    _online = online;
    if (online && was == false) unawaited(_fire());
  }

  Future<void> _fire() async {
    if (_disposed || _reading) return;
    _reading = true;
    try {
      await _read();
    } catch (e) {
      debugPrint('saved copy refresher: read failed: $e');
    } finally {
      _reading = false;
    }
  }

  void dispose() {
    _disposed = true;
    unawaited(_sub?.cancel());
    _sub = null;
    _lifecycle?.dispose();
    _lifecycle = null;
  }
}
