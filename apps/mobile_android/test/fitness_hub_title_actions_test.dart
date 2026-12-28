// ignore_for_file: avoid_relative_lib_imports
// Every Fitness tab keeps its page-level actions at the end of the hub's
// title row, level with the title: the run list's cloud slot and Races &
// courses' help as buttons, everything else behind the ⋮ after them
// (decisions § 3337). History drew its cloud slot alone in a
// row of its own under the strip, with nothing at the title's end. These
// measure where each tab's actions are laid out, on the hub itself.
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, PageHeader;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/fitness_hub_screen.dart';
import '../lib/training_service.dart';
import 'app_font.dart';

const _sync = Key('runs-sync-slot');
const _help = Key('help-how-this-works');
const _menu = Key('hub-menu');
const _bodyRow = Key('hub-tab-controls');

/// What each tab shows at the end of the title row, in order, signed out
/// with both modalities on. Plans asks for a sign-in and offers nothing.
const _expected = <String, List<Key>>{
  'History': [_sync],
  'Runs': [_menu],
  'Gym': [_menu],
  'Nutrition': [_menu],
  'Plans': [],
  'Races & courses': [_help, _menu],
  'Routes': [_menu],
};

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

  Run run(String id) => Run(
        id: id,
        startedAt: DateTime.now(),
        duration: const Duration(minutes: 25),
        distanceMetres: 5000,
        source: RunSource.app,
      );

  Future<void> pumpHub(
    WidgetTester tester, {
    Size size = const Size(412, 915),
    double textScale = 1,
    ThemeData? theme,
    Locale? locale,
    List<Run> synced = const [],
    List<Run> unsynced = const [],
    bool lift = false,
    Map<String, Object> storedPrefs = const {
      'show_gym': true,
      'show_nutrition': true,
    },
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(storedPrefs);
    final prefs = Preferences();
    await prefs.init();
    final runStore = LocalRunStore();
    await runStore.init(overrideDirectory: tmp('title_runs_'));
    final routeStore = LocalRouteStore();
    await routeStore.init(overrideDirectory: tmp('title_routes_'));
    final gymStore = LocalGymStore();
    await gymStore.init(overrideDirectory: tmp('title_gym_'));
    final foodStore = LocalFoodStore();
    await foodStore.init(overrideDirectory: tmp('title_food_'));
    await tester.runAsync(() async {
      if (synced.isNotEmpty) await runStore.saveManyFromRemote(synced);
      for (final r in unsynced) {
        await runStore.save(r);
      }
      // A logged lift makes History the cross-modal timeline, which has no
      // search or range of its own.
      if (lift) {
        await gymStore.replaceFromServer([
          (
            workout: {
              'id': 'l1',
              'title': 'Leg day',
              'started_at': DateTime.now().toUtc().toIso8601String(),
            },
            sets: [
              {
                'exercise_name': 'Squat',
                'set_index': 0,
                'reps': 5,
                'weight_kg': 100,
              },
            ],
          ),
        ]);
      }
    });
    await tester.pumpWidget(MaterialApp(
      theme: theme ?? AppTheme.light,
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: FitnessHubScreen(
        apiClient: null,
        runStore: runStore,
        routeStore: routeStore,
        gymStore: gymStore,
        foodStore: foodStore,
        preferences: prefs,
        training: TrainingService(),
      ),
    ));
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    final tab =
        find.descendant(of: find.byType(TabBar), matching: find.text(label));
    // Only the strip scrolls to the tab: `ensureVisible` would scroll the page
    // under it too and collapse the title these tests measure against.
    final stripScroll = tester.state<ScrollableState>(find
        .descendant(of: find.byType(TabBar), matching: find.byType(Scrollable))
        .first);
    await stripScroll.position.ensureVisible(tester.renderObject(tab));
    await tester.pump();
    await tester.tap(tab);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  Finder title(String text) => find.descendant(
      of: find.byType(PageHeader), matching: find.text(text));

  /// The actions of the showing tab, checked against the title row: in
  /// [keys]' order from the title to the row's end, each a full touch target
  /// level with the title, above the strip, and none of them anywhere else.
  Map<Key, Rect> expectTitleRow(
    WidgetTester tester,
    String tab,
    List<Key> keys, {
    required double width,
    String titleText = 'Fitness',
  }) {
    expect(find.byType(AppBar).hitTestable(), findsNothing,
        reason: '$tab: the title has collapsed into the compact bar');
    final name = tester.getRect(title(titleText));
    final strip = tester.getRect(find.byType(TabBar));
    final rects = <Key, Rect>{};
    for (final key in [_sync, _help, _menu]) {
      expect(find.byKey(key), keys.contains(key) ? findsOneWidget : findsNothing,
          reason: '$tab: $key');
    }
    var edge = name.right;
    for (final key in keys) {
      final rect = tester.getRect(find.byKey(key));
      rects[key] = rect;
      expect(rect.width, greaterThanOrEqualTo(48), reason: '$tab: $key');
      expect(rect.height, greaterThanOrEqualTo(48), reason: '$tab: $key');
      expect(rect.center.dy, moreOrLessEquals(name.center.dy, epsilon: 1),
          reason: '$tab: $key is not level with the title');
      expect(rect.bottom, lessThanOrEqualTo(strip.top),
          reason: '$tab: $key is not above the strip');
      expect(rect.left, greaterThanOrEqualTo(edge),
          reason: '$tab: $key overlaps what is before it');
      edge = rect.right;
    }
    if (keys.isNotEmpty) {
      expect(edge, width, reason: '$tab: the row does not end at the edge');
    }
    return rects;
  }

  for (final (name, size, scale) in [
    ('a 412 dp phone', const Size(412, 915), 1.0),
    ('320 dp at twice the text size', const Size(320, 640), 2.0),
  ]) {
    for (final (themeName, theme) in [
      ('light', AppTheme.light),
      ('dark', AppTheme.dark),
    ]) {
      testWidgets(
          'on $name, $themeName, each tab\'s actions sit at the end of the '
          'title row, the ⋮ and the cloud slot each in one seat',
          (tester) async {
        await pumpHub(tester,
            size: size,
            textScale: scale,
            theme: theme,
            lift: true,
            unsynced: [run('r1')]);
        Rect? menuSeat;
        Rect? syncSeat;
        for (final MapEntry(key: tab, value: keys) in _expected.entries) {
          if (tab != 'History') await openTab(tester, tab);
          final rects = expectTitleRow(tester, tab, keys, width: size.width);
          if (rects[_menu] case final menu?) {
            expect(menu, menuSeat ??= menu,
                reason: '$tab: the ⋮ moved from where the last tab had it');
          }
          syncSeat ??= rects[_sync];
        }
        expect(syncSeat, menuSeat,
            reason: 'alone in the row, the cloud slot has the ⋮\'s seat');

        await openTab(tester, 'History');
        final back =
            expectTitleRow(tester, 'History', const [_sync], width: size.width);
        expect(back[_sync], syncSeat,
            reason: 'the cloud slot came back somewhere else');
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('History has no row of its own under the strip: the timeline '
      'starts where the strip ends', (tester) async {
    await pumpHub(tester, synced: [run('r1')], lift: true);
    expect(find.text('Leg day'), findsOneWidget);
    expect(find.byKey(_bodyRow), findsNothing);
    final strip = tester.getRect(find.byType(TabBar));
    final list = tester.getRect(find
        .descendant(
            of: find.byKey(const PageStorageKey('fitness-all')),
            matching: find.byType(RefreshIndicator))
        .first);
    expect(list.top, strip.bottom);
  });

  testWidgets('the cloud slot keeps its name and its badge in the title row',
      (tester) async {
    await pumpHub(tester, unsynced: [run('r1'), run('r2')]);
    final slot = find.byKey(_sync);
    expect(find.descendant(of: slot, matching: find.byIcon(Icons.cloud_upload)),
        findsOneWidget);
    expect(find.descendant(of: slot, matching: find.text('2')), findsOneWidget);
    expect(find.byTooltip('Sync 2 runs'), findsOneWidget);
    final handle = tester.ensureSemantics();
    expect(tester.getSemantics(slot).tooltip, 'Sync 2 runs');
    handle.dispose();
  });

  testWidgets('signed out with nothing to upload, the slot says Offline and '
      'is disabled, in the same seat', (tester) async {
    await pumpHub(tester, synced: [run('r1')]);
    final slot = find.byKey(_sync);
    expect(find.descendant(of: slot, matching: find.byIcon(Icons.cloud_off)),
        findsOneWidget);
    expect(find.byTooltip('Offline'), findsOneWidget);
    expect(tester.widget<IconButton>(slot).onPressed, isNull);
    expectTitleRow(tester, 'History', const [_sync], width: 412);
  });

  testWidgets('with Runs leading the strip, the cloud slot is the seat '
      'before the ⋮, which stays where the other tabs have it',
      (tester) async {
    await pumpHub(tester, unsynced: [run('r1')], storedPrefs: const {});
    final runs = expectTitleRow(tester, 'Runs', const [_sync, _menu],
        width: 412, titleText: 'Training');
    expect(tester.takeException(), isNull);
    expect(runs[_sync]!.right, runs[_menu]!.left);
    await openTab(tester, 'Routes');
    final routes = expectTitleRow(tester, 'Routes', const [_menu],
        width: 412, titleText: 'Training');
    expect(routes[_menu], runs[_menu]);
    await openTab(tester, 'Runs');
    final back = expectTitleRow(tester, 'Runs', const [_sync, _menu],
        width: 412, titleText: 'Training');
    expect(back[_sync], runs[_sync]);
  });

  testWidgets('a Runs tab with no runs has no row holding a lone date range',
      (tester) async {
    await pumpHub(tester);
    await openTab(tester, 'Runs');
    expect(
        find.descendant(
            of: find.byKey(const PageStorageKey('fitness-runs')),
            matching: find.byKey(_bodyRow)),
        findsNothing);
    expect(find.byIcon(Icons.calendar_month), findsNothing);
  });

  testWidgets('with runs, the Runs tab keeps its search and date range in '
      'its own row under the strip', (tester) async {
    await pumpHub(tester, synced: [run('r1')]);
    await openTab(tester, 'Runs');
    final row = find.descendant(
        of: find.byKey(const PageStorageKey('fitness-runs')),
        matching: find.byKey(_bodyRow));
    expect(row, findsOneWidget);
    expect(
        find.descendant(of: row, matching: find.byIcon(Icons.calendar_month)),
        findsOneWidget);
    expect(tester.getRect(row).top,
        greaterThanOrEqualTo(tester.getRect(find.byType(TabBar)).bottom));
  });

  // Last in the file: the app's font stays loaded once it is, and the cases
  // above measure in the test font.
  group('at 320 dp and twice the text size, in the app\'s font,', () {
    setUpAll(loadAppFont);

    /// The hub's name in its title row: every word whole on one line, clear
    /// of [first], and no smaller than it is at the ordinary text size.
    Rect expectWholeWords(WidgetTester tester, String name, Key first) {
      final finder = title(name);
      final text = tester.renderObject<RenderParagraph>(finder);
      expect(text.didExceedMaxLines, isFalse, reason: name);
      for (final word in RegExp(r'\S+').allMatches(name)) {
        final lines = {
          for (final box in text.getBoxesForSelection(TextSelection(
              baseOffset: word.start, extentOffset: word.end)))
            box.top.round(),
        };
        expect(lines, hasLength(1),
            reason: '"${word[0]}" in "$name" breaks mid-word');
      }
      final size = text.text.style!.fontSize!;
      expect(text.textScaler.scale(size), greaterThanOrEqualTo(size),
          reason: name);
      final rect = tester.getRect(finder);
      expect(rect.right,
          lessThanOrEqualTo(tester.getRect(find.byKey(first)).left),
          reason: '$name runs under a button');
      return rect;
    }

    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);

      testWidgets('the name of a hub with neither modality stands whole '
          'beside both buttons ($locale)', (tester) async {
        await pumpHub(tester,
            size: const Size(320, 640),
            textScale: 2,
            locale: locale,
            unsynced: [run('r1')],
            storedPrefs: const {});
        expectTitleRow(tester, 'Runs', const [_sync, _menu],
            width: 320, titleText: l10n.navTraining);
        final onRuns = expectWholeWords(tester, l10n.navTraining, _sync);
        await openTab(tester, FitnessTab.routes.label(l10n));
        expectTitleRow(tester, 'Routes', const [_menu],
            width: 320, titleText: l10n.navTraining);
        expect(expectWholeWords(tester, l10n.navTraining, _menu), onRuns,
            reason: 'the title changed size or place with the tab');
        expect(tester.takeException(), isNull);
      });

      testWidgets('the name of a hub with both modalities stands whole '
          'beside both buttons ($locale)', (tester) async {
        await pumpHub(tester,
            size: const Size(320, 640),
            textScale: 2,
            locale: locale,
            lift: true,
            unsynced: [run('r1')]);
        final onHistory = expectWholeWords(tester, l10n.navFitness, _sync);
        await openTab(tester, FitnessTab.races.label(l10n));
        expectTitleRow(tester, 'Races & courses', const [_help, _menu],
            width: 320, titleText: l10n.navFitness);
        expect(expectWholeWords(tester, l10n.navFitness, _help), onHistory,
            reason: 'the title changed size or place with the tab');
        expect(tester.takeException(), isNull);
      });
    }
  });
}
