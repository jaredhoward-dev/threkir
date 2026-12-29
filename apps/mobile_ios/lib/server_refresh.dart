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
/// - One asked for while another is out waits for it and reads again: the one
///   out may have read before the change it was asked for.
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

  /// Called once per refresh, as soon as any read is answered. `forced` says
  /// someone asked for it, so a read already out may predate what they changed.
  final void Function({required bool forced}) onServerReached;
  final bool Function() signedIn;
  final ValueListenable<bool>? busy;
  final Duration minInterval;
  final Duration readTimeout;
  final DateTime Function() _now;

  AppLifecycleListener? _lifecycle;
  DateTime? _answeredAt;
  _Round? _running;
  Future<_Round?>? _next;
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
    if (busy?.value == false && _owed) unawaited(refresh(force: true));
  }

  /// Never throws. [force] is a runner asking for it; [only] limits it to
  /// those reads (the launch, which reads the settings itself). A limited
  /// refresh stands apart: it neither holds off nor stands in for a whole one,
  /// so a resume or a pull during it, or just after, still reads everything.
  Future<void> refresh({bool force = false, Set<String>? only}) =>
      _round(force: force, only: only).then((round) => round?.done);

  /// A whole refresh a runner asked for, resolving as soon as the read called
  /// [name] is in: whether the server answered it and the phone took the
  /// answer. So a screen that must say whether one thing was loaded makes no
  /// read of its own beside this one. False when nothing was read (signed out,
  /// or a run is recording and the refresh is owed). Null when no read has
  /// that name.
  Future<bool?> refreshAnswering(String name) async {
    if (!reads.containsKey(name)) return null;
    final round = await _round(force: true);
    return await round?.answers[name] ?? false;
  }

  Future<_Round?> _round({required bool force, Set<String>? only}) {
    if (only != null) {
      if (!signedIn()) return Future.value();
      if (busy?.value == true) {
        _owed = true;
        return Future.value();
      }
      return Future.value(_readAll(only, whole: false, forced: force));
    }
    final running = _running;
    if (running != null) {
      if (!force) return Future.value(running);
      return _next ??= running.done.then((_) {
        _next = null;
        return _round(force: true);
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
    final round = _readAll(null, whole: true, forced: force);
    _running = round;
    unawaited(round.done.whenComplete(() {
      if (identical(_running, round)) _running = null;
    }));
    return Future.value(round);
  }

  /// For a read to ask before it applies what it read: a run started while it
  /// was out is left alone, and the refresh made again when the run ends.
  bool get mayApply {
    if (busy?.value != true) return true;
    _owed = true;
    return false;
  }

  _Round _readAll(
    Set<String>? only, {
    required bool whole,
    required bool forced,
  }) {
    final startedAt = _now();
    var reached = false;
    final answers = {
      for (final MapEntry(key: name, value: read) in reads.entries)
        if (only == null || only.contains(name)) name: _readOne(name, read),
    };
    final done = Future.wait([
      for (final answer in answers.values)
        answer.then((answered) {
          if (!answered || reached || !mayApply) return;
          reached = true;
          if (whole) _answeredAt = startedAt;
          try {
            onServerReached(forced: forced);
          } catch (e) {
            debugPrint('server refresh: telling the plan readers failed: $e');
          }
        }),
    ]);
    return (answers: answers, done: done);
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

typedef _Round = ({Map<String, Future<bool>> answers, Future<void> done});

ServerRefresh? _active;

void registerActiveServerRefresh(ServerRefresh? refresh) => _active = refresh;

/// After the runner changed something on the server from this phone (an
/// Undo, a Start plan, removing an app): read everything again now, so the
/// plan's readers (the widget, the shortcuts and both watches) follow.
Future<void> refreshAfterServerChange() =>
    _active?.refresh(force: true) ?? Future.value();

/// The same refresh, for a change whose own read is one of the refresh's:
/// whether the read called [name] was answered, so the caller reads nothing
/// itself. Null when nothing registered reads by that name.
Future<bool?> refreshAnsweringAfterServerChange(String name) =>
    _active?.refreshAnswering(name) ?? Future.value();

/// A pull to refresh: the page's [own] read, and everything else the app keeps
/// from the server beside it. Resolves with the page's own read.
Future<void> pullToRefresh(Future<void> Function() own) {
  unawaited(_active?.refresh(force: true));
  return own();
}
