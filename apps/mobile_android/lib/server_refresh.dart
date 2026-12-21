import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import 'backend_timeout.dart';

/// Brings the phone up to date with what changed on the server while it was
/// away: on web, by a coach, by an import or by a connected assistant.
///
/// The one owner of "the app came back, read again" for data more than one
/// screen shows. It runs [reads] when the app resumes and on a pull to
/// refresh, then calls [onServerReached] so the plan's readers (Today, the
/// plan screens, the runner menu, the home-screen widget and both watches)
/// read theirs.
///
/// - Every read fails on its own (layered resilience): one throwing, timing
///   out or finding nothing new never stops the others.
/// - A resume within [minInterval] of the last refresh the server answered
///   does nothing; a pull always reads. An unanswered refresh does not count,
///   so coming back with signal a moment later reads at once.
/// - Nothing is read while [busy] (a run is recording): the recorder keeps the
///   workout, units and cues it started with. One is made when it ends.
class ServerRefresh {
  ServerRefresh({
    required this.reads,
    required this.onServerReached,
    required this.signedIn,
    this.busy,
    this.minInterval = const Duration(minutes: 1),
    this.readTimeout = kBackendLoadTimeout,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// By name, for the log. Each resolves whether the server answered.
  final Map<String, Future<bool> Function()> reads;

  /// Called once per refresh, as soon as any read is answered.
  final VoidCallback onServerReached;
  final bool Function() signedIn;
  final ValueListenable<bool>? busy;
  final Duration minInterval;
  final Duration readTimeout;
  final DateTime Function() _now;

  AppLifecycleListener? _lifecycle;
  DateTime? _answeredAt;
  Future<void>? _running;
  Future<void>? _forcedAgain;
  bool _owed = false;

  void start() {
    _lifecycle ??= AppLifecycleListener(onResume: () => unawaited(refresh()));
    busy?.addListener(_onBusyChanged);
  }

  void dispose() {
    _lifecycle?.dispose();
    _lifecycle = null;
    busy?.removeListener(_onBusyChanged);
  }

  void _onBusyChanged() {
    if (busy?.value == false && _owed) unawaited(refresh());
  }

  /// Never throws. [afterChange] is a change this phone just made on the
  /// server: a refresh already in flight may have read before it, so one more
  /// whole read follows it. [force] is a runner asking for it; [only] limits it to
  /// those reads (the launch, which reads the settings itself). A limited
  /// refresh stands apart: it neither holds off nor stands in for a whole one,
  /// so a resume or a pull during it, or just after, still reads everything.
  Future<void> refresh({
    bool force = false,
    Set<String>? only,
    bool afterChange = false,
  }) {
    if (only != null) {
      if (!signedIn()) return Future.value();
      if (busy?.value == true) {
        _owed = true;
        return Future.value();
      }
      return _readAll(only, whole: false);
    }
    final running = _running;
    if (running != null) {
      if (!afterChange) return running;
      // Its reads may predate the change that asked for this one, so read
      // again once it ends rather than handing back its answer.
      return _forcedAgain ??= running.then((_) {
        _forcedAgain = null;
        return refresh(force: true);
      });
    }
    if (!signedIn()) return Future.value();
    if (busy?.value == true) {
      _owed = true;
      return Future.value();
    }
    final last = _answeredAt;
    if (!force && last != null) {
      final since = _now().difference(last);
      if (!since.isNegative && since < minInterval) return Future.value();
    }
    _owed = false;
    late final Future<void> run;
    run = _readAll(null, whole: true).whenComplete(() {
      if (identical(_running, run)) _running = null;
    });
    return _running = run;
  }

  /// For a read to ask before it applies what it read: a run started while it
  /// was out is left alone, and the refresh made again when the run ends.
  bool get mayApply {
    if (busy?.value != true) return true;
    _owed = true;
    return false;
  }

  Future<void> _readAll(Set<String>? only, {required bool whole}) async {
    final startedAt = _now();
    var reached = false;
    await Future.wait([
      for (final MapEntry(key: name, value: read) in reads.entries)
        if (only == null || only.contains(name))
          _readOne(name, read).then((answered) {
            if (!answered || reached || !mayApply) return;
            reached = true;
            if (whole) _answeredAt = startedAt;
            try {
              onServerReached();
            } catch (e) {
              debugPrint('server refresh: telling the plan readers failed: $e');
            }
          }),
    ]);
  }

  Future<bool> _readOne(String name, Future<bool> Function() read) async {
    try {
      return await read().timeout(readTimeout);
    } catch (e) {
      debugPrint('server refresh: $name failed: $e');
      return false;
    }
  }
}

ServerRefresh? _active;

void registerActiveServerRefresh(ServerRefresh? refresh) => _active = refresh;

/// After the runner changed something on the server from this phone (an
/// Undo, a Start plan, removing an app): read everything again now, so the
/// plan's readers (the widget, the shortcuts and both watches) follow.
Future<void> refreshAfterServerChange() =>
    _active?.refresh(force: true, afterChange: true) ?? Future.value();

/// A pull to refresh: the page's [own] read, and everything else the app keeps
/// from the server beside it. Resolves with the page's own read.
Future<void> pullToRefresh(Future<void> Function() own) {
  unawaited(_active?.refresh(force: true));
  return own();
}
