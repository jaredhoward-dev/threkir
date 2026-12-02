import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../lib/crash_context.dart';
import '../lib/screen_names.dart';

/// Error reporting's view of a death outside Dart (decisions § 2700): the
/// native captures the Sentry options switch on, the Android exit record
/// reported on the next launch, and the screen trail that names where the
/// app was.
class _Bridge extends ProcessExitBridge {
  const _Bridge(this.exit);

  final ProcessExit? exit;

  @override
  Future<ProcessExit?> previousExit() async => exit;
}

class ProbeScreen extends StatelessWidget {
  const ProbeScreen({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('probe'));
}

/// A root screen that names itself, as the shell does with its first page.
class _SelfReporting extends StatefulWidget {
  const _SelfReporting(this.trail, this.name);

  final ScreenTrail trail;
  final String name;

  @override
  State<_SelfReporting> createState() => _SelfReportingState();
}

class _SelfReportingState extends State<_SelfReporting> {
  @override
  void initState() {
    super.initState();
    widget.trail.enter(widget.name);
  }

  @override
  Widget build(BuildContext context) => const ProbeScreen();
}

const _dsn = 'https://key@sentry.invalid/1';

void main() {
  test('every native capture is switched on, with no identity attached', () {
    final options = SentryFlutterOptions();
    configureErrorReporting(options, dsn: _dsn, release: '1.34.0');

    expect(options.dsn, _dsn);
    expect(options.release, '1.34.0');
    expect(options.environment, 'production');
    expect(options.sendDefaultPii, isFalse);
    expect(options.enableNativeCrashHandling, isTrue);
    expect(options.enableTombstone, isTrue);
    expect(options.anrEnabled, isTrue);
    expect(options.enableAppHangTracking, isTrue);
    expect(options.enableWatchdogTerminationTracking, isTrue);
    expect(options.enableAutoNativeBreadcrumbs, isTrue);
  });

  test('a dev release reports as development', () {
    final options = SentryFlutterOptions();
    configureErrorReporting(options, dsn: _dsn, release: 'dev');
    expect(options.environment, 'development');
  });

  test('the channel name matches ProcessExitBridge.kt', () {
    expect(processExitChannelName, 'run_app/process_exit');
  });

  test('an exit record from the bridge becomes a fatal, grouped event', () {
    final exit = ProcessExit.fromMap({
      'reason': 'low_memory',
      'timestamp': 1764590400000,
      'importance': 100,
      'pssKb': 812000,
      'rssKb': 905000,
      'screen': 'races/courses',
      'description': 'lmk',
    });
    final event = processExitEvent(exit);

    expect(event.level, SentryLevel.fatal);
    expect(event.timestamp,
        DateTime.fromMillisecondsSinceEpoch(1764590400000, isUtc: true));
    expect(event.tags, {
      'exit.reason': 'low_memory',
      'exit.screen': 'races/courses',
    });
    expect(event.fingerprint, ['process-exit', 'low_memory', 'races/courses']);
    expect(event.message!.formatted, contains('races/courses'));
    expect(event.contexts['process_exit'], {
      'reason': 'low_memory',
      'screen': 'races/courses',
      'importance': 100,
      'pss_kb': 812000,
      'rss_kb': 905000,
      'description': 'lmk',
    });
  });

  test('reportPreviousExit sends one event, and nothing without a record',
      () async {
    final sent = <SentryEvent>[];
    Future<void> capture(SentryEvent e) async => sent.add(e);

    await reportPreviousExit(bridge: const _Bridge(null), capture: capture);
    expect(sent, isEmpty);

    await reportPreviousExit(
      bridge: _Bridge(ProcessExit(
        reason: 'possible_low_memory',
        at: DateTime.utc(2026, 12, 1),
      )),
      capture: capture,
    );
    expect(sent, hasLength(1));
    expect(sent.single.tags!['exit.screen'], 'unknown');
  });

  test('a failed send costs the report, not the launch', () async {
    await reportPreviousExit(
      bridge: _Bridge(
        ProcessExit(reason: 'low_memory', at: DateTime.utc(2026)),
      ),
      capture: (_) async => throw StateError('offline'),
    );
  });

  group('ScreenTrail', () {
    test('records nothing until reporting is enabled', () {
      final crumbs = <Breadcrumb>[];
      final notes = <String>[];
      final trail = ScreenTrail()..enter('shell/home');
      expect(trail.enabled, isFalse);

      trail.enable(
        addBreadcrumb: crumbs.add,
        leaveNote: (s) async => notes.add(s),
      );
      // Enabling leaves the current screen as the note, so the bridge can
      // tell this process had reporting on.
      expect(crumbs, isEmpty);
      expect(notes, ['shell/home']);

      trail
        ..enter('hub/races')
        ..enter('hub/races')
        ..enter('races/courses');
      expect(crumbs.map((c) => c.data), [
        {'from': 'shell/home', 'to': 'hub/races'},
        {'from': 'hub/races', 'to': 'races/courses'},
      ]);
      expect(crumbs.every((c) => c.category == 'navigation'), isTrue);
      expect(notes, ['shell/home', 'hub/races', 'races/courses']);
    });

    test('a process with no screen yet still leaves a note', () {
      final notes = <String>[];
      ScreenTrail().enable(
        addBreadcrumb: (_) {},
        leaveNote: (s) async => notes.add(s),
      );
      expect(notes, ['launch']);
    });

    test('a failing note or breadcrumb never throws into navigation', () {
      final trail = ScreenTrail()
        ..enable(
          addBreadcrumb: (_) => throw StateError('hub closed'),
          leaveNote: (_) async => throw StateError('no binder'),
        );
      trail.enter('shell/you');
      expect(trail.current, 'shell/you');
    });
  });

  testWidgets('the observer names builder routes by their Screen widget',
      (tester) async {
    final trail = ScreenTrail();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      navigatorObservers: [ScreenTrailObserver(trail)],
      home: const Text('home'),
    ));
    await tester.pump();
    expect(trail.current, 'unnamed');

    navigator.currentState!
        .push(MaterialPageRoute<void>(builder: (_) => const ProbeScreen()));
    await tester.pumpAndSettle();
    expect(trail.current, 'ProbeScreen');

    // A dialog keeps the page under it as the screen.
    showDialog<void>(
      context: navigator.currentContext!,
      builder: (_) => const AlertDialog(content: Text('sure?')),
    );
    await tester.pumpAndSettle();
    expect(trail.current, 'ProbeScreen');
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(trail.current, 'ProbeScreen');

    navigator.currentState!.push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: 'settings/privacy'),
      builder: (_) => const Text('privacy'),
    ));
    await tester.pumpAndSettle();
    expect(trail.current, 'settings/privacy');

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(trail.current, 'ProbeScreen');
  });

  testWidgets('a ScreenName wins over the class of the Screen it builds',
      (tester) async {
    final trail = ScreenTrail();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      navigatorObservers: [ScreenTrailObserver(trail)],
      home: const Text('home'),
    ));
    navigator.currentState!.push(MaterialPageRoute<void>(
      settings: ScreenName.runDetail.settings,
      builder: (_) => const ProbeScreen(),
    ));
    await tester.pumpAndSettle();
    expect(trail.current, 'run/detail');
  });

  testWidgets('Back returns to the view a covered page last reported',
      (tester) async {
    final trail = ScreenTrail();
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      navigatorObservers: [ScreenTrailObserver(trail)],
      home: _SelfReporting(trail, 'shell/home'),
    ));
    await tester.pumpAndSettle();
    expect(trail.current, 'shell/home',
        reason: 'the unnamed root takes what reported itself under it');

    navigator.currentState!.push(MaterialPageRoute<void>(
      settings: ScreenName.races.settings,
      builder: (_) => const ProbeScreen(),
    ));
    await tester.pumpAndSettle();
    expect(trail.current, 'races');
    trail.enter('races/courses');

    navigator.currentState!.push(MaterialPageRoute<void>(
      settings: ScreenName.parkCourse.settings,
      builder: (_) => const ProbeScreen(),
    ));
    await tester.pumpAndSettle();
    expect(trail.current, 'park/course');

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(trail.current, 'races/courses');

    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(trail.current, 'shell/home');
  });

  test('main turns the trail and the exit report on only inside the consent '
      'gate', () {
    final src = File('lib/main.dart').readAsStringSync();
    final gate = src.indexOf('if (shouldUseSentry) {');
    final orElse = src.indexOf('} else {', gate);
    final enable = src.indexOf('screenTrail.enable(');
    final init = src.indexOf('await SentryFlutter.init(');
    final report = src.indexOf('reportPreviousExit()');
    expect(gate, greaterThan(0));
    expect(enable, allOf(greaterThan(gate), lessThan(init)));
    expect(report, allOf(greaterThan(init), lessThan(orElse)));
    expect('screenTrail.enable('.allMatches(src), hasLength(1));
    expect('reportPreviousExit('.allMatches(src), hasLength(1));
    expect(src, contains('configureErrorReporting('));
    expect(src, contains('ScreenTrailObserver()'));
  });
}
