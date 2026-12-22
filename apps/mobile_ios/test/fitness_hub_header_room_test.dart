// ignore_for_file: avoid_relative_lib_imports
// decisions § 2610: the Training hub's shared top chrome (the title row, the
// strip, and each tab's control row) took a third of a 412 dp phone before
// any content, and at 320 dp / 2x the Explore map was nearly hidden. These
// pin the room the change gives back, measured on the laid-out hub.
import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, HubTabBody, MapFirstPage;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/explore_screen.dart';
import '../lib/screens/fitness_hub_screen.dart';
import '../lib/training_service.dart';
import 'three_button_nav_bar.dart' show kThreeButtonNavBar;
import 'worst_case_layout.dart';

const _statusBar = 24.0;

void main() {
  setUpAll(() => initializeDateFormatting());

  final dirs = <Directory>[];
  tearDown(() {
    for (final d in dirs) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    dirs.clear();
  });

  Directory tmp(String prefix) {
    final d = Directory.systemTemp.createTempSync(prefix);
    dirs.add(d);
    return d;
  }

  /// The hub with Training's four tabs and runs enough to scroll. The Runs
  /// list opens on "this week", which on a Monday morning keeps only the
  /// runs since midnight of a seed that reaches 15 h back, too few to
  /// scroll, so the seed shows under "all".
  Future<Widget> hub(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({
      'runs_filters_v1': jsonEncode({'range': 'all'}),
    });
    final prefs = Preferences();
    await prefs.init();
    final runStore = LocalRunStore();
    await runStore.init(overrideDirectory: tmp('room_runs_'));
    final routeStore = LocalRouteStore();
    await routeStore.init(overrideDirectory: tmp('room_routes_'));
    final gymStore = LocalGymStore();
    await gymStore.init(overrideDirectory: tmp('room_gym_'));
    final foodStore = LocalFoodStore();
    await foodStore.init(overrideDirectory: tmp('room_food_'));
    await tester.runAsync(() => runStore.saveManyFromRemote([
          for (var i = 0; i < 30; i++)
            Run(
              id: 'r$i',
              startedAt: DateTime.now().subtract(Duration(minutes: 30 * i)),
              duration: const Duration(minutes: 25),
              distanceMetres: 5000,
              source: RunSource.app,
            ),
        ]));
    return FitnessHubScreen(
      apiClient: null,
      runStore: runStore,
      routeStore: routeStore,
      gymStore: gymStore,
      foodStore: foodStore,
      preferences: prefs,
      training: TrainingService(),
      selectedTab: ValueNotifier(FitnessTab.runs),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> openTab(WidgetTester tester, int index) async {
    final tab = find
        .descendant(of: find.byType(TabBar), matching: find.byType(Tab))
        .at(index);
    await tester.ensureVisible(tab);
    await tester.tap(tab);
    await settle(tester);
  }

  Future<void> openExplore(WidgetTester tester) async {
    await openTab(tester, 3);
    final chip = find.byKey(const ValueKey('tab-view-routes'));
    await tester.ensureVisible(chip.first);
    await tester.tap(chip.first);
    await settle(tester);
  }

  /// Explore's map: the page under the strip, with nothing stacked above it.
  Rect exploreMap(WidgetTester tester) => tester.getRect(find.descendant(
      of: find.byType(ExploreScreen),
      matching: find.byType(MapFirstPage)));

  Rect strip(WidgetTester tester) => tester.getRect(find.byType(TabBar));

  /// The showing tab's content, and the scroll position of its list.
  Element content(WidgetTester tester, double width) => find
      .descendant(
          of: find.byType(HubTabBody), matching: find.byType(RefreshIndicator))
      .evaluate()
      .firstWhere((e) {
        final r = tester.getRect(find.byElementPredicate((x) => x == e));
        return r.left >= 0 && r.left < width;
      });

  ScrollPosition listPosition(WidgetTester tester, double width) {
    final body = content(tester, width);
    return tester
        .state<ScrollableState>(find
            .descendant(
                of: find.byElementPredicate((x) => x == body),
                matching: find.byType(Scrollable))
            .first)
        .position;
  }

  /// Where the showing tab's content starts: under its control row.
  double contentTop(WidgetTester tester, double width) => tester
      .getRect(find.byElementPredicate((x) => x == content(tester, width)))
      .top;

  group('on a 412 dp phone', () {
    Future<void> pumpPhone(WidgetTester tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      tester.view.padding =
          const FakeViewPadding(top: _statusBar, bottom: kThreeButtonNavBar);
      tester.view.viewPadding =
          const FakeViewPadding(top: _statusBar, bottom: kThreeButtonNavBar);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: await hub(tester),
      ));
      await settle(tester);
    }

    // A tab with a ⋮ (Runs, Races) made the title row 72 dp and its
    // neighbours 56, so the strip moved 16 dp on every switch between them.
    testWidgets('the strip sits at one height on every tab, under a title row '
        'no taller than the compact bar', (tester) async {
      await pumpPhone(tester);
      for (var i = 0; i < 4; i++) {
        await openTab(tester, i);
        expect(strip(tester).top, _statusBar + kToolbarHeight,
            reason: 'tab $i');
      }
    });

    // decisions § 2611: Explore's view row, chip line and search held 116 dp
    // above a map strip; the map is the page now, its controls float on it.
    // The view chips are a solid row over the map's top (§ 3162).
    testWidgets('Explore is all map under the strip, the view chips over its '
        'top edge, then Search and Filters', (tester) async {
      await pumpPhone(tester);
      await openExplore(tester);
      expect(find.byType(TextField), findsNothing);
      expect(exploreMap(tester).top, strip(tester).bottom,
          reason: 'no control row between the strip and the map');
      final map = exploreMap(tester);
      final chips = tester.getRect(
          find.byKey(const ValueKey('routes-view-bar')).hitTestable().first);
      expect(chips.top, map.top);
      expect(chips.height, lessThan(72), reason: 'one row of chips');
      for (final key in ['explore-search', 'explore-filters']) {
        final r = tester.getRect(
            find.byKey(ValueKey(key)).hitTestable().first);
        expect(map.contains(r.center), isTrue, reason: key);
        expect(r.top, greaterThanOrEqualTo(chips.bottom), reason: key);
        expect(r.top - chips.bottom, lessThan(64),
            reason: '$key right under the chips');
      }
    });

    // Runs' search, filters and kind chips held 116 dp above a list on the
    // move; scrolling down gives the list that height, scrolling up returns
    // it.
    testWidgets('a list on the move starts right under the strip, and the '
        'controls come back on the way up', (tester) async {
      await pumpPhone(tester);
      final rest = contentTop(tester, 412);
      expect(rest, greaterThan(strip(tester).bottom + 100));
      expect(listPosition(tester, 412).maxScrollExtent,
          greaterThan(rest - strip(tester).bottom),
          reason: 'the row only hides over a list that scrolls further than '
              'the row is tall; fewer rows than that leave it in place');
      final gesture = await tester.startGesture(const Offset(206, 640));
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(0, -30));
        await tester.pump();
      }
      expect(contentTop(tester, 412), strip(tester).bottom,
          reason: 'the control row has gone under the strip');
      await gesture.moveBy(const Offset(0, 50));
      await tester.pump();
      expect(contentTop(tester, 412), strip(tester).bottom + 50,
          reason: 'it comes back in step with the finger');
      await gesture.moveBy(const Offset(0, 200));
      await tester.pump();
      expect(contentTop(tester, 412), rest);
      await gesture.up();
      await settle(tester);
    });
  });

  // At 2x the title row wraps taller than the compact bar, and a map never
  // scrolls it away: Explore's map kept it above for good.
  worstCaseTestWidgets('Explore\'s map collapses the hub title into the '
      'compact bar, and every tab fits with its controls hidden',
      (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(locale: locale, home: await hub(tester)));
    await settle(tester);
    // The harness has no status bar.
    expect(strip(tester).top, greaterThan(kToolbarHeight),
        reason: 'at 2x the title row is taller than the bar');

    await openExplore(tester);
    expect(strip(tester).top, kToolbarHeight,
        reason: 'the map got the title row\'s room');
    expectNoOverflow(tester, 'Explore, title collapsed');
    expect(exploreMap(tester).top, strip(tester).bottom);
    // Search and Filters fit side by side at 2x on 320 dp.
    for (final key in ['explore-search', 'explore-filters']) {
      final r = tester.getRect(find.byKey(ValueKey(key)).hitTestable().first);
      expect(r.right, lessThanOrEqualTo(kWorstCasePhone.width), reason: key);
      expect(r.left, greaterThanOrEqualTo(0), reason: key);
    }
    expect(find.byType(TextField), findsNothing);

    await openTab(tester, 0);
    final gesture = await tester.startGesture(
        Offset(kWorstCasePhone.width / 2, kWorstCasePhone.height * 0.75));
    for (var i = 0; i < 12; i++) {
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump();
    }
    expect(contentTop(tester, kWorstCasePhone.width), strip(tester).bottom,
        reason: 'Runs\' controls slid away under the strip');
    expectNoOverflow(tester, 'Runs, controls hidden');
    await gesture.up();
    await settle(tester);
  });
}
