// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;

import '../lib/event_park_course_picker.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/social_service.dart';
import '../lib/widgets/event_park_course_picker.dart';
import 'app_font.dart';
import 'prompt_whole.dart';

const _closed = ParkCourseOption(
  id: 'pc1',
  name: 'Lake Loop',
  parkName: 'Pocahontas State Park',
  distanceM: 5000,
  status: 'closed',
);

class _Social extends SocialService {
  _Social({this.linked = _closed});
  final ParkCourseOption? linked;

  @override
  Future<ParkCourseOption?> fetchParkCourseOption(String id) async => linked;

  @override
  Future<List<ParkCourseOption>> searchParkCoursesForEvent(String q) async =>
      const [];
}

Future<List<String?>> _pump(WidgetTester tester, SocialService social,
    {String? initial}) async {
  final changes = <String?>[];
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: SingleChildScrollView(
        child: EventParkCoursePicker(
          social: social,
          initialCourseId: initial,
          onChanged: changes.add,
        ),
      ),
    ),
  ));
  await tester.pump();
  return changes;
}

void main() {
  testWidgets('a linked course that has closed says so, and Remove course '
      'clears the link', (tester) async {
    final changes = await _pump(tester, _Social(), initial: 'pc1');
    expect(find.text('Lake Loop'), findsOneWidget);
    expect(find.byKey(const Key('event-park-course-closed')), findsOneWidget);
    expect(find.byKey(const Key('event-park-course-permit')), findsOneWidget);
    await tester.tap(find.byKey(const Key('event-park-course-clear')));
    await tester.pump();
    expect(changes, [null]);
    expect(find.byKey(const Key('event-park-course-search')), findsOneWidget);
  });

  testWidgets('a linked course the reader can no longer see says so',
      (tester) async {
    await _pump(tester, _Social(linked: null), initial: 'pc1');
    expect(
        find.text(
            "This event names a park course that can't be shown right now."),
        findsOneWidget);
  });

  testWidgets('one letter does not search; a search with no match says so',
      (tester) async {
    await _pump(tester, _Social());
    final search = find.byKey(const Key('event-park-course-search'));
    await tester.enterText(search, 'l');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('event-park-course-empty')), findsNothing);
    await tester.enterText(search, 'lake');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byKey(const Key('event-park-course-empty')), findsOneWidget);
  });

  for (final scale in kPromptTextScales) {
    testWidgets('Remove course shows its whole label in German at ${scale}x '
        'text', (tester) async {
      await loadAppFont();
      useSmallPhone(tester, scale);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: EventParkCoursePicker(
                social: _Social(), initialCourseId: 'pc1', onChanged: (_) {}),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expectButtonWhole(
          tester, find.byKey(const Key('event-park-course-clear')));
    });
  }
}
