// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/course_group_runs.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/social_service.dart';
import '../lib/widgets/park_course_group_runs.dart';
import '../lib/widgets/unverified_tag.dart';

class _Social extends SocialService {
  _Social(this.answer, {this.capped = false});
  final bool capped;
  final Future<List<CourseGroupRun>> Function(List<String> ids) answer;
  final asked = <List<String>>[];

  @override
  Future<CourseGroupRunList> fetchCourseGroupRuns(
    List<String> courseIds, {
    DateTime? now,
  }) async {
    asked.add(courseIds);
    return (runs: await answer(courseIds), capped: capped);
  }
}

CourseGroupRun _run(String id, String courseId, {bool hostRun = false}) =>
    CourseGroupRun(
      id: id,
      title: 'Run $id',
      next: DateTime.utc(2026, 12, 19, 13),
      timezone: 'UTC',
      courseId: courseId,
      hostName: hostRun ? 'Sam' : 'Riverside Runners',
      hostRun: hostRun,
      path: hostRun ? '/events/$id' : '/clubs/riverside/events/$id',
    );

Future<void> _pump(WidgetTester tester, ParkCourseGroupRuns widget) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: widget)),
  ));
  await tester.pump();
}

void main() {
  testWidgets('the course screen lists its runs with their hosts',
      (tester) async {
    final social = _Social((_) async => [
          _run('e1', 'c1'),
          _run('e2', 'c1', hostRun: true),
        ]);
    await _pump(
        tester,
        ParkCourseGroupRuns(
          social: social,
          courses: const [(id: 'c1', name: 'Lake Loop')],
        ));
    expect(social.asked, [
      ['c1'],
    ]);
    expect(find.text('Group runs on this course'), findsOneWidget);
    expect(find.text('Run e1'), findsOneWidget);
    expect(find.textContaining('Hosted by Riverside Runners'), findsOneWidget);
    expect(find.textContaining('Posted by Sam'), findsOneWidget);
    expect(find.textContaining('On Lake Loop'), findsNothing);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('park-group-run-e2')),
            matching: find.byType(UnverifiedTag)),
        findsOneWidget);
  });

  testWidgets('the park screen names the course on every row', (tester) async {
    final social = _Social((_) async => [_run('e1', 'c2')]);
    await _pump(
        tester,
        ParkCourseGroupRuns(
          social: social,
          parkScope: true,
          courses: const [
            (id: 'c1', name: 'Lake Loop'),
            (id: 'c2', name: 'Ridge Loop'),
          ],
        ));
    expect(find.text('Group runs in this park'), findsOneWidget);
    expect(find.textContaining('On Ridge Loop'), findsOneWidget);
  });

  final rows = find.byType(ListTile);
  final moreButton = find.byKey(const ValueKey('park-group-runs-more'));
  final cappedLine = find.byKey(const ValueKey('park-group-runs-capped'));

  Future<void> pumpRuns(WidgetTester tester, int count,
      {bool capped = false}) {
    return _pump(
        tester,
        ParkCourseGroupRuns(
          key: ValueKey('runs-$count-$capped'),
          social: _Social(
              (_) async => [for (var i = 0; i < count; i++) _run('e$i', 'c1')],
              capped: capped),
          courses: const [(id: 'c1', name: 'Lake Loop')],
        ));
  }

  Future<void> pressMore(WidgetTester tester) async {
    await tester.ensureVisible(moreButton);
    await tester.tap(moreButton);
    await tester.pump();
  }

  testWidgets('show more reveals the rest in place and then goes away',
      (tester) async {
    await pumpRuns(tester, 18);
    expect(rows, findsNWidgets(5));
    expect(find.text('Show 10 more'), findsOneWidget);
    await pressMore(tester);
    expect(rows, findsNWidgets(15));
    expect(find.text('Show 3 more'), findsOneWidget);
    await pressMore(tester);
    expect(rows, findsNWidgets(18));
    expect(moreButton, findsNothing);
    expect(cappedLine, findsNothing);
  });

  testWidgets('five runs show no button', (tester) async {
    await pumpRuns(tester, 5);
    expect(rows, findsNWidgets(5));
    expect(moreButton, findsNothing);
  });

  testWidgets('a list the server cut says so once every run is shown',
      (tester) async {
    await pumpRuns(tester, 7, capped: true);
    expect(cappedLine, findsNothing);
    await pressMore(tester);
    expect(rows, findsNWidgets(7));
    expect(moreButton, findsNothing);
    expect(cappedLine, findsOneWidget);
  });

  testWidgets('none and a failed read both leave the section out',
      (tester) async {
    await _pump(
        tester,
        ParkCourseGroupRuns(
          social: _Social((_) async => const []),
          courses: const [(id: 'c1', name: 'Lake Loop')],
        ));
    expect(find.byKey(const ValueKey('park-group-runs')), findsNothing);
    await _pump(
        tester,
        ParkCourseGroupRuns(
          key: const ValueKey('failing'),
          social: _Social((_) async => throw Exception('offline')),
          courses: const [(id: 'c1', name: 'Lake Loop')],
        ));
    expect(find.byKey(const ValueKey('park-group-runs')), findsNothing);
  });
}
