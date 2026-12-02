import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// What error reporting can say about a death that leaves no stack
/// (decisions § 2700): which screen was showing, and, on Android, why the OS
/// ended the last process. Everything here runs only once `main` has turned
/// error reporting on, so an opted-out launch records nothing.
///
/// Screen names are the fixed route names in `screen_names.dart`, tab and
/// view names, and for a route with no name a widget type name; never an id,
/// a name a runner typed, a place or a reading.

/// The Sentry options this app runs with. Each native capture is set
/// explicitly, the defaults included, so an SDK bump that changed one would
/// fail `crash_context_test.dart` rather than quietly stop a kind of report.
void configureErrorReporting(
  SentryFlutterOptions options, {
  required String dsn,
  required String release,
}) {
  options.dsn = dsn;
  options.release = release;
  options.tracesSampleRate = 0.1;
  options.environment = release == 'dev' ? 'development' : 'production';
  // audit/app-store-privacy (2026-05-25): the Play Data Safety form and the
  // iOS Privacy Manifest declare crash data as "not linked to user", so no
  // client IP or device identifier is attached.
  options.sendDefaultPii = false;
  // Java and Kotlin exceptions, NDK signals (Android); SentryCrash (iOS).
  options.enableNativeCrashHandling = true;
  // Android 12+: the OS's own tombstone for a native crash, every thread's
  // stack, merged with the NDK report rather than sent twice.
  options.enableTombstone = true;
  // Android: a main thread blocked for 5 s, and on 11+ the OS's ANR record,
  // reported on the next launch.
  options.anrEnabled = true;
  // iOS: a main thread blocked for 2 s.
  options.enableAppHangTracking = true;
  // iOS: an OS kill for memory or a watchdog, reported on the next launch.
  options.enableWatchdogTerminationTracking = true;
  // Low-memory warnings and app lifecycle from the OS, as breadcrumbs.
  options.enableAutoNativeBreadcrumbs = true;
}

const processExitChannelName = 'run_app/process_exit';

/// Android `ProcessExitBridge.kt`. iOS has no exit record: its OS kills come
/// through [SentryFlutterOptions.enableWatchdogTerminationTracking].
class ProcessExitBridge {
  const ProcessExitBridge();

  static const _channel = MethodChannel(processExitChannelName);

  /// Leaves [screen] where the OS returns it if this process is killed.
  Future<void> setScreen(String screen) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('setScreen', {'screen': screen});
    } catch (e) {
      debugPrint('process exit setScreen failed: $e');
    }
  }

  /// The previous process's death, when it is one to report.
  Future<ProcessExit?> previousExit() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw =
          await _channel.invokeMethod<Map<Object?, Object?>>('previousExit');
      return raw == null ? null : ProcessExit.fromMap(raw);
    } catch (e) {
      debugPrint('process exit read failed: $e');
      return null;
    }
  }
}

/// One record of how the OS ended the app, as the bridge sends it.
class ProcessExit {
  const ProcessExit({
    required this.reason,
    required this.at,
    this.importance,
    this.pssKb,
    this.rssKb,
    this.screen,
    this.description,
  });

  factory ProcessExit.fromMap(Map<Object?, Object?> map) {
    final ms = map['timestamp'];
    return ProcessExit(
      reason: map['reason'] as String? ?? 'unknown',
      at: ms is int
          ? DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true)
          : DateTime.now().toUtc(),
      importance: map['importance'] as int?,
      pssKb: map['pssKb'] as int?,
      rssKb: map['rssKb'] as int?,
      screen: map['screen'] as String?,
      description: map['description'] as String?,
    );
  }

  final String reason;
  final DateTime at;
  final int? importance;
  final int? pssKb;
  final int? rssKb;
  final String? screen;
  final String? description;
}

/// The event for [exit]: fatal, dated when the process died, grouped by
/// reason and screen so one leaking screen is one issue.
SentryEvent processExitEvent(ProcessExit exit) {
  final screen = exit.screen ?? 'unknown';
  return SentryEvent(
    timestamp: exit.at,
    level: SentryLevel.fatal,
    message: SentryMessage('The OS ended the app (${exit.reason}) on $screen'),
    tags: {'exit.reason': exit.reason, 'exit.screen': screen},
    fingerprint: ['process-exit', exit.reason, screen],
    contexts: Contexts()
      ..['process_exit'] = {
        'reason': exit.reason,
        'screen': screen,
        if (exit.importance != null) 'importance': exit.importance,
        if (exit.pssKb != null) 'pss_kb': exit.pssKb,
        if (exit.rssKb != null) 'rss_kb': exit.rssKb,
        if (exit.description != null) 'description': exit.description,
      },
  );
}

/// Reports the previous process's death once, if there is one to report.
Future<void> reportPreviousExit({
  ProcessExitBridge bridge = const ProcessExitBridge(),
  Future<void> Function(SentryEvent event)? capture,
}) async {
  final exit = await bridge.previousExit();
  if (exit == null) return;
  final send = capture ?? (e) => Sentry.captureEvent(e);
  try {
    await send(processExitEvent(exit));
  } catch (e) {
    debugPrint('process exit report failed: $e');
  }
}

/// The screen that is showing, as a breadcrumb trail and as the note a killed
/// process leaves behind. Silent until [enable]; the shell's pages, the
/// hub's tabs and pushed routes all report into the one [screenTrail].
class ScreenTrail {
  void Function(Breadcrumb crumb)? _addBreadcrumb;
  Future<void> Function(String screen)? _leaveNote;
  String? _current;

  String? get current => _current;

  bool get enabled => _addBreadcrumb != null;

  void enable({
    required void Function(Breadcrumb crumb) addBreadcrumb,
    required Future<void> Function(String screen) leaveNote,
  }) {
    _addBreadcrumb = addBreadcrumb;
    _leaveNote = leaveNote;
    // A process with reporting on always leaves a note, even one killed
    // before its first screen: the bridge treats a missing note as opted out.
    _note(_current ?? 'launch');
  }

  void enter(String screen) {
    if (screen == _current) return;
    final from = _current;
    _current = screen;
    final add = _addBreadcrumb;
    if (add == null) return;
    try {
      add(Breadcrumb(
        type: 'navigation',
        category: 'navigation',
        data: {'from': ?from, 'to': screen},
      ));
    } catch (e) {
      debugPrint('screen breadcrumb failed: $e');
    }
    _note(screen);
  }

  void _note(String screen) {
    final leave = _leaveNote;
    if (leave == null) return;
    unawaited(leave(screen).catchError((Object e) {
      debugPrint('screen note failed: $e');
    }));
  }
}

final screenTrail = ScreenTrail();

/// Reports each page route to [trail] by its route name, the `ScreenName`
/// every route this app pushes carries (decisions § 2723). A route without
/// one, the app's root among them, is named once it has built: by what
/// reported itself from inside it (the shell's pages), else by the type of
/// its first `...Screen` widget, which an obfuscated build would not keep.
///
/// A page another page covers keeps the last screen it showed, a hub tab or
/// a Races & courses view, so Back returns the trail to that and not to the
/// page's bare name. Dialogs and sheets leave the page under them as the
/// screen.
class ScreenTrailObserver extends NavigatorObserver {
  ScreenTrailObserver([ScreenTrail? trail]) : trail = trail ?? screenTrail;

  final ScreenTrail trail;
  final _names = Expando<String>();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _cover(previousRoute);
    _show(route);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null) _show(newRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) _show(previousRoute);
  }

  /// [route] is going under a new page: what the trail shows now is the last
  /// screen [route] showed.
  void _cover(Route<dynamic>? route) {
    final current = trail.current;
    if (route is PageRoute && current != null && _names[route] != null) {
      _names[route] = current;
    }
  }

  void _show(Route<dynamic> route) {
    if (route is! PageRoute) return;
    final known = _names[route];
    if (known != null) {
      trail.enter(known);
      return;
    }
    final named = route.settings.name;
    if (named != null && named != '/') {
      _names[route] = named;
      trail.enter(named);
      return;
    }
    final before = trail.current;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final reported = trail.current;
      final selfReported =
          route.isCurrent && reported != null && reported != before;
      final name = selfReported ? reported : screenNameOf(route);
      _names[route] = name;
      if (route.isCurrent && !selfReported) trail.enter(name);
    });
  }
}

final _screenType = RegExp(r'^[A-Z][A-Za-z0-9]*Screen$');

/// The type name of the first `...Screen` widget under [route]'s content,
/// searched breadth-first and bounded, or `unnamed`.
@visibleForTesting
String screenNameOf(ModalRoute<dynamic> route) {
  final root = route.subtreeContext;
  if (root is! Element) return 'unnamed';
  var frontier = <Element>[root];
  var visited = 0;
  while (frontier.isNotEmpty && visited < 400) {
    final next = <Element>[];
    for (final element in frontier) {
      visited++;
      final type = element.widget.runtimeType.toString();
      if (_screenType.hasMatch(type)) return type;
      element.visitChildElements(next.add);
    }
    frontier = next;
  }
  return 'unnamed';
}
