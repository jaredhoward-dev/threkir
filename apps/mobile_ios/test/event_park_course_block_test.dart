// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/event_park_course.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart' show formatDistanceForPref;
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
}) => tester.pumpWidget(
  MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: EventParkCourseBlock(
        course: course,
        ownDistanceM: ownDistanceM,
        onOpen: onOpen ?? () {},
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
}
