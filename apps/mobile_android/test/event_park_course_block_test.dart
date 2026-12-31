// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show IdentityAvatar;

import '../lib/event_park_course.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart' show formatDistanceForPref, formatEffortTime;
import '../lib/widgets/event_park_course_block.dart';

EventParkCourse _course({String status = 'open', String? reopens}) =>
    parseEventParkCourse({
      'id': 'pc1',
      'slug': 'lake-loop-5k',
      'status': status,
      'season_reopens_on': reopens,
      'global_segments': {'name': 'Lake Loop 5 km', 'distance_m': 5000},
      'parks': {
        'name': 'Pocahontas State Park',
        'slug': 'pocahontas',
        'region_code': 'US-VA',
      },
    })!;

Future<void> _pump(
  WidgetTester tester,
  EventParkCourse course, {
  double? ownDistanceM,
  VoidCallback? onOpen,
  List<({EventCourseTime time, String? name, String? avatarUrl})>? times =
      const [],
  bool timesFailed = false,
  VoidCallback? onRetryTimes,
  void Function(String runId)? onOpenRun,
  VoidCallback? onRun,
  bool runBusy = false,
}) => tester.pumpWidget(
  MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: EventParkCourseBlock(
        course: course,
        ownDistanceM: ownDistanceM,
        onOpen: onOpen ?? () {},
        times: times,
        timesFailed: timesFailed,
        onRetryTimes: onRetryTimes ?? () {},
        onOpenRun: onOpenRun,
        onRun: onRun,
        runBusy: runBusy,
      ),
    ),
  ),
);

void main() {
  testWidgets('names the course and opens it on a tap', (tester) async {
    var opened = 0;
    await _pump(tester, _course(), onOpen: () => opened++);
    expect(find.text('Runs Lake Loop 5 km'), findsOneWidget);
    expect(find.text('Pocahontas State Park'), findsOneWidget);
    await tester.tap(find.byKey(const Key('event-park-course-link')));
    expect(opened, 1);
  });

  testWidgets('offers Run this course on an open course when the screen '
      'passes the action', (tester) async {
    var runs = 0;
    await _pump(tester, _course(), onRun: () => runs++);
    await tester.tap(find.widgetWithText(FilledButton, 'Run this course'));
    expect(runs, 1);

    await _pump(tester, _course());
    expect(find.byKey(const Key('event-park-course-run')), findsNothing);
  });

  testWidgets('never offers the run on a closed or seasonally closed course', (
    tester,
  ) async {
    for (final status in ['closed', 'seasonal']) {
      await _pump(tester, _course(status: status), onRun: () {});
      expect(find.byKey(const Key('event-park-course-run')), findsNothing);
    }
  });

  testWidgets('the run button is off while the course loads', (tester) async {
    var runs = 0;
    await _pump(tester, _course(), onRun: () => runs++, runBusy: true);
    await tester.tap(find.byKey(const Key('event-park-course-run')));
    expect(runs, 0);
  });

  testWidgets("shows the course's length only when the event gives none", (
    tester,
  ) async {
    await _pump(tester, _course());
    expect(
      find.text('Course distance ${formatDistanceForPref(5000)}'),
      findsOneWidget,
    );
    await _pump(tester, _course(), ownDistanceM: 10000);
    expect(find.byKey(const Key('event-park-course-distance')), findsNothing);
  });

  testWidgets('says nothing about status for an open course', (tester) async {
    await _pump(tester, _course());
    expect(find.byKey(const Key('event-park-course-closure')), findsNothing);
  });

  testWidgets('says when the course is closed', (tester) async {
    await _pump(tester, _course(status: 'closed'));
    expect(
      find.text(
        'This course is closed right now. Check the course page before you go.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('names a seasonal closure with its reopening day', (
    tester,
  ) async {
    await _pump(tester, _course(status: 'seasonal', reopens: '2027-04-01'));
    expect(
      find.text(
        'This course is in a seasonal closure. It reopens Apr 1, 2027.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('names a seasonal closure with no usable day', (tester) async {
    await _pump(tester, _course(status: 'seasonal'));
    expect(
      find.text('This course is in a seasonal closure right now.'),
      findsOneWidget,
    );
  });

  testWidgets('lists the course times, each opening its run', (tester) async {
    final opened = <String>[];
    EventCourseTime t(String effort, String user, double secs) =>
        EventCourseTime(
          effortId: effort,
          runId: 'run-$effort',
          userId: user,
          startedAt: DateTime.utc(2027, 3, 6, 8),
          seconds: secs,
        );
    await _pump(tester, _course(),
        times: [
          (
            time: t('e1', 'u1', 1320),
            name: 'Ana Runner',
            avatarUrl: 'https://cdn.example/ana.jpg'
          ),
          (
            time: t('e2', 'abcd1234-0000-0000-0000-000000000000', 1500),
            name: null,
            avatarUrl: null
          ),
        ],
        onOpenRun: opened.add);
    IdentityAvatar avatar(String effort) => tester.widget<IdentityAvatar>(
          find.descendant(
            of: find.byKey(ValueKey('event-course-time-$effort')),
            matching: find.byType(IdentityAvatar),
          ),
        );
    expect(avatar('e1').imageUrl, 'https://cdn.example/ana.jpg');
    expect(avatar('e1').seed, 'u1');
    expect(avatar('e2').imageUrl, isNull,
        reason: 'no photo from the read falls back to the initial');
    expect(avatar('e2').name, 'Runner #ABCD');
    expect(find.text('Course times from this run'), findsOneWidget);
    expect(find.text('Ana Runner'), findsOneWidget);
    expect(find.text('Runner #ABCD'), findsOneWidget,
        reason: 'a runner with no name reads as their handle');
    expect(find.text(formatEffortTime(1320)), findsOneWidget);
    await tester.tap(find.text('Ana Runner'));
    expect(opened, ['run-e1']);
  });

  testWidgets('says when there are no times, while they load, and when the '
      'read failed', (tester) async {
    await _pump(tester, _course());
    expect(find.byKey(const Key('event-course-times-empty')), findsOneWidget);
    await _pump(tester, _course(), times: null);
    expect(find.text('Loading course times…'), findsOneWidget);
    await _pump(tester, _course(), timesFailed: true);
    expect(find.text("Couldn't load the course times."), findsOneWidget);
    expect(find.byKey(const Key('event-course-times-empty')), findsNothing,
        reason: 'a failed read is never "no times yet"');
  });

  testWidgets('a failed read offers Retry, which asks for the times again', (
    tester,
  ) async {
    var retries = 0;
    await _pump(tester, _course(),
        timesFailed: true, onRetryTimes: () => retries++);
    await tester.tap(find.descendant(
      of: find.byKey(const Key('event-course-times-failed')),
      matching: find.text('Retry'),
    ));
    expect(retries, 1);
    await _pump(tester, _course(), onRetryTimes: () => retries++);
    expect(find.text('Retry'), findsNothing);
  });

  testWidgets('announces a failed read and nothing else in the list', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    bool live(Finder text) => tester
        .getSemantics(text)
        .getSemanticsData()
        .flagsCollection
        .isLiveRegion;
    await _pump(tester, _course(), timesFailed: true);
    expect(live(find.text("Couldn't load the course times.")), isTrue);
    await _pump(tester, _course());
    expect(live(find.byKey(const Key('event-course-times-empty'))), isFalse);
    handle.dispose();
  });
}
