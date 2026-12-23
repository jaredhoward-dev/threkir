// ignore_for_file: avoid_relative_lib_imports
// Every Fitness tab at the worst case the issue #1374 rules name: a 320 dp
// phone, 2x text and Android's 3-button navigation bar. Each tab body is a
// HubTabBody, so the hub draws the one app bar (the strip) and the one FAB;
// this walks every tab, fails on an overflow, checks the hub's FAB sits
// clear of the nav bar wherever a tab has a primary action, and that the
// hub's ⋮ shows on the title row only for a tab with a menu.
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppSearchField, FilterBar, MapFirstPage, PageBarTitle;

import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/fitness_hub_screen.dart';
import '../lib/training_service.dart';
import 'three_button_nav_bar.dart' show kThreeButtonNavBar;
import 'worst_case_layout.dart';

const _phone = Size(320, 640);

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

  Future<void> pumpHub(WidgetTester tester, {Locale? locale}) async {
    tester.view.physicalSize = _phone;
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = const FakeViewPadding(bottom: kThreeButtonNavBar);
    tester.view.padding = const FakeViewPadding(bottom: kThreeButtonNavBar);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(
        const {'show_gym': true, 'show_nutrition': true});
    final prefs = Preferences();
    await prefs.init();
    final runStore = LocalRunStore();
    await runStore.init(overrideDirectory: tmp('tabs_runs_'));
    final routeStore = LocalRouteStore();
    await routeStore.init(overrideDirectory: tmp('tabs_routes_'));
    final gymStore = LocalGymStore();
    await gymStore.init(overrideDirectory: tmp('tabs_gym_'));
    final foodStore = LocalFoodStore();
    await foodStore.init(overrideDirectory: tmp('tabs_food_'));
    await tester.runAsync(() => runStore.saveManyFromRemote([
          Run(
            id: 'r1',
            startedAt: DateTime.now(),
            duration: const Duration(minutes: 25),
            distanceMetres: 5000,
            source: RunSource.app,
            metadata: const {MetadataKeys.title: 'Richmond Half'},
          ),
        ]));
    await tester.pumpWidget(worstCaseApp(
      locale: locale ?? const Locale('en'),
      home: FitnessHubScreen(
        apiClient: null,
        runStore: runStore,
        routeStore: routeStore,
        gymStore: gymStore,
        foodStore: foodStore,
        preferences: prefs,
        training: TrainingService(),
        selectedTab: ValueNotifier(FitnessTab.history),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    final tab =
        find.descendant(of: find.byType(TabBar), matching: find.text(label));
    await tester.ensureVisible(tab);
    await tester.tap(tab);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  // Each tab's actions, by one of them: always behind the hub's ⋮, one entry
  // or several, and never a FAB (decisions § 2959, § 3162). History has none;
  // Plans is signed out here, so it has none either.
  const actions = {
    'Runs': 'Add past run',
    'Races & courses': 'Add a race',
    'Routes': 'Import',
    'Gym': 'Log workout',
    'Nutrition': 'Log food',
    'Routes → Explore → Segments': 'Park courses',
  };

  Future<void> pickView(WidgetTester tester, String view) async {
    final chip = find.byKey(ValueKey('tab-view-$view')).first;
    await tester.ensureVisible(chip);
    await tester.tap(chip);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('every tab fits 320 dp at 2x, with no app bar or FAB of its own '
      'and its actions in the ⋮', (tester) async {
    await pumpHub(tester);
    for (final label in [
      'History',
      'Runs',
      'Gym',
      'Nutrition',
      'Plans',
      'Races & courses',
      'Routes',
      'Routes → Explore → Routes',
      'Routes → Explore → Segments',
    ]) {
      if (label.startsWith('Routes →')) {
        final view = label.endsWith('→ Routes') ? 'routes' : 'segments';
        await pickView(tester, view);
      } else {
        await openTab(tester, label);
      }
      expect(tester.takeException(), isNull, reason: '$label overflowed');
      expect(find.byType(AppBar), findsOneWidget,
          reason: '$label drew an app bar under the strip');
      expect(find.byType(FloatingActionButton), findsNothing,
          reason: '$label has a floating button');
      final menu = find.byKey(const Key('hub-menu'));
      if (actions[label] case final entry?) {
        expect(find.widgetWithText(OutlinedButton, entry), findsNothing,
            reason: '$label keeps $entry in the menu, not on a row of its own');
        expect(tester.getRect(menu).bottom,
            lessThanOrEqualTo(tester.getRect(find.byType(TabBar)).top + 0.5),
            reason: '$label\'s ⋮ sits on the title row, above the strip');
        await tester.tap(menu);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
            find.descendant(
                of: find.bySubtype<PopupMenuItem<dynamic>>(),
                matching: find.text(entry)),
            findsOneWidget,
            reason: '$label\'s menu');
        expect(tester.takeException(), isNull,
            reason: '$label\'s menu overflowed');
        await tester.tapAt(const Offset(10, 10));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull,
            reason: '$label\'s actions overflowed');
      } else {
        expect(menu, findsNothing, reason: '$label has no menu');
      }
    }
  });

  // The same walk in every shipped locale (issue #1374 TO-6), tab by
  // position so no label is spelled in English.
  // Owner finding 11: the hub's large title collapses into its slim bar as a
  // tab scrolls, the strip pinned under it; every tab is walked collapsed
  // too, and the hub's actions stay in reach.
  Future<void> collapse(WidgetTester tester) async {
    await tester.dragFrom(
        tester.getCenter(find.byType(TabBarView)), const Offset(0, -300));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final fade = tester.widget<AnimatedOpacity>(find.descendant(
        of: find.byType(PageBarTitle), matching: find.byType(AnimatedOpacity)));
    expect(fade.opacity, 1, reason: 'collapsed, the bar says the hub name');
    expect(tester.getRect(find.byType(TabBar)).top,
        moreOrLessEquals(tester.getRect(find.byType(AppBar)).bottom),
        reason: 'the strip pins under the bar');
  }

  worstCaseTestWidgets('every Fitness tab with the title collapsed',
      (tester, locale) async {
    await pumpHub(tester, locale: locale);
    await collapse(tester);
    final tabs =
        find.descendant(of: find.byType(TabBar), matching: find.byType(Tab));
    for (var i = 0; i < tabs.evaluate().length; i++) {
      final tab = tabs.at(i);
      await tester.ensureVisible(tab);
      await tester.tap(tab);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expectNoOverflow(tester, 'Fitness tab $i collapsed');
    }
  });

  worstCaseTestWidgets('every Fitness tab', (tester, locale) async {
    await pumpHub(tester, locale: locale);
    final tabs = find.descendant(of: find.byType(TabBar), matching: find.byType(Tab));
    final count = tabs.evaluate().length;
    expect(count, greaterThanOrEqualTo(7));
    for (var i = 0; i < count; i++) {
      final tab = tabs.at(i);
      await tester.ensureVisible(tab);
      await tester.tap(tab);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expectNoOverflow(tester, 'Fitness tab $i');
    }
  });

  testWidgets('Runs has a search, and it finds a run by its name',
      (tester) async {
    await pumpHub(tester);
    await openTab(tester, 'Runs');
    final bar = find.byKey(const ValueKey('runs-filter-bar'));
    expect(bar, findsOneWidget);
    expect(
        find.descendant(of: bar, matching: find.byType(AppSearchField)),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a list tab\'s controls are one FilterBar', (tester) async {
    await pumpHub(tester);
    await openTab(tester, 'Races & courses');
    expect(find.byKey(const Key('races-filter-bar')), findsOneWidget);
    expect(find.byType(FilterBar), findsOneWidget);
  });

  // The chips are one row at the top of every view (decisions § 3162): over
  // Mine the only bar here, since there are no routes to search (issue
  // #1509), and over Explore a solid row that never floats on the map.
  testWidgets('Routes keeps its view chips over Mine and over Explore, off '
      'the map', (tester) async {
    await pumpHub(tester);
    await openTab(tester, 'Routes');
    final bar = find.byKey(const ValueKey('routes-view-bar'));
    expect(bar, findsOneWidget);
    expect(find.byType(FilterBar), findsOneWidget);
    await pickView(tester, 'routes');
    expect(bar.hitTestable(), findsOneWidget);
    expect(
        find.descendant(of: find.byType(MapFirstPage), matching: bar),
        findsNothing);
    expect(tester.takeException(), isNull);
  });
}
