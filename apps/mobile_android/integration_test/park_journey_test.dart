import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import '../lib/park_courses.dart';
import '../lib/preferences.dart';
import '../lib/screens/fitness_hub_screen.dart';
import '../lib/screens/home_screen.dart';
import '../lib/screens/park_courses_screen.dart';
import '../lib/screens/races_screen.dart';
import '../lib/screens/run_screen.dart';
import '../lib/screens/today_screen.dart';
import 'app_harness.dart';

/// A widget whose key is `<prefix><id>` and nothing more: the park and course
/// cards share their prefix with the keyed lines inside them
/// (`races-any-time-park-away-…`, `park-course-name-…`).
Finder _cardKeyed(String prefix, Set<String> inner) =>
    find.byWidgetPredicate((w) {
      final key = w.key;
      if (key is! ValueKey<String> || !key.value.startsWith(prefix)) {
        return false;
      }
      final rest = key.value.substring(prefix.length);
      return !inner.any(rest.startsWith);
    });

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
      'a park course picked on its park page reaches the recorder through '
      'Run this course', (tester) async {
    await launchApp(onboarded: true);

    await pumpUntilFound(tester, find.byType(NavigationBar),
        describe: 'the cold launch to reach the Home shell');
    final l10n = l10nOf(tester, find.byType(HomeScreen));
    await pumpUntilFound(tester, find.byType(TodayScreen).hitTestable(),
        describe: 'the dashboard to be the visible page');

    Finder navItem(String label) => find.descendant(
        of: find.byType(NavigationBar), matching: find.text(label));
    final hubLabel = navItem(l10n.navFitness).evaluate().isNotEmpty
        ? l10n.navFitness
        : l10n.navTraining;
    await tester.tap(navItem(hubLabel));
    await pumpUntilFound(tester, find.byType(FitnessHubScreen).hitTestable(),
        describe: 'the $hubLabel tab to show the hub');

    final racesTab = find.descendant(
        of: find.byType(TabBar),
        matching: find.text(l10n.runSurfaceTabRacesCourses));
    await pumpUntilFound(tester, racesTab,
        describe: 'the Races & courses tab on the hub strip');
    await tester.ensureVisible(racesTab);
    await tester.tap(racesTab);
    await pumpUntilFound(tester, find.byType(RacesScreen).hitTestable(),
        describe: 'the Races & courses tab to show its page');

    // The view chips are drawn only with a session, so this is also the wait
    // for the seed auto-login.
    final coursesChip =
        find.widgetWithText(ChoiceChip, l10n.racesShowCourses);
    await pumpUntilFound(tester, coursesChip,
        describe: 'the Courses chip, which needs the seed sign-in');
    await tester.tap(coursesChip);

    final parkCards = _cardKeyed('races-any-time-park-', {'away-', 'link-'});
    await pumpUntilFound(tester, parkCards,
        describe: 'a park card under Run any time');
    final parkCard = parkCards.first;
    await tester.ensureVisible(parkCard);
    final card = tester.widget<ParkCard>(
        find.descendant(of: parkCard, matching: find.byType(ParkCard)));
    final park = card.listing.park;
    final courses = card.courses;
    expect(courses, isNotNull, reason: '${park.name} lists its courses');
    // A closed course has no Run this course.
    final course =
        courses!.firstWhere((c) => courseOffersWayfinding(c.status));
    await tester.tap(find.descendant(of: parkCard, matching: find.text(park.name)));

    final courseCard = find.byKey(ValueKey('park-course-${course.id}'));
    await pumpUntilFound(tester, find.byType(ParkScreen),
        describe: 'the park page for ${park.name}');
    await pumpUntilFound(tester, courseCard,
        describe: 'the course card for ${course.name}');
    await tester.ensureVisible(courseCard);
    await tester.tap(courseCard);

    final runThisCourse = find.byKey(const Key('park-picked-run'));
    await pumpUntilFound(tester, find.byKey(const Key('park-picked-course')),
        describe: 'the picked course card pinned under the park page');
    await pumpUntilFound(tester, runThisCourse,
        describe: 'Run this course on the picked course');
    await tester.tap(runThisCourse);

    await pumpUntilFound(tester, find.byType(RunScreen).hitTestable(),
        describe: 'the Run tab to come forward with the course');
    await pumpUntilGone(tester, find.byType(ParkScreen),
        describe: 'the park page to finish leaving');
    expect(find.byType(RacesScreen).hitTestable(), findsNothing);
    expect(Navigator.of(tester.element(find.byType(HomeScreen))).canPop(),
        isFalse,
        reason: 'nothing stays pushed above the shell');

    // The route behind a catalogue course carries its segment's name and
    // distance (private.load_park_catalogue), which is what the recorder's
    // Following card shows.
    await pumpUntilFound(tester, find.text(l10n.runFollowing),
        describe: 'the Following card on the recorder');
    final following = find
        .ancestor(
            of: find.text(l10n.runFollowing), matching: find.byType(Material))
        .first;
    expect(find.descendant(of: following, matching: find.text(course.name)),
        findsOneWidget);
    expect(
        find.descendant(
            of: following,
            matching: find.text(formatDistanceForPref(course.distanceM))),
        findsOneWidget);
    expect(find.text(l10n.runChangeRoute), findsOneWidget);
  });
}
