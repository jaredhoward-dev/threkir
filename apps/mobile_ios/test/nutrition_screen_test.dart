import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart'
    show
        FoodLogRow,
        MealTemplateItemRow,
        MealTemplateRow,
        RecipeIngredientRow,
        RecipeRow,
        Run,
        RunSource,
        UserProfileRow;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart' show HubTabBody;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/changed_items.dart';
import '../lib/deleted_items.dart';
import '../lib/diary_day.dart';
import '../lib/disclosure_state.dart';
import '../lib/local_food_store.dart';
import '../lib/local_meal_template_store.dart';
import '../lib/local_recipe_store.dart';
import '../lib/local_run_store.dart';
import '../lib/nutrition_totals.dart' show mealSlots;
import '../lib/preferences.dart';
import '../lib/screens/nutrition_meal_detail_screen.dart';
import '../lib/screens/nutrition_screen.dart';
import '../lib/screens/settings_body_metrics_screen.dart';
import '../lib/settings_sync.dart';
import '../lib/widgets/nutrition_day_picker.dart';
import '../lib/widgets/nutrition_edit_sheet.dart';
import '../lib/widgets/nutrition_log_sheet.dart';
import '../lib/widgets/nutrition_meal_card.dart';
import '../lib/widgets/nutrition_water_card.dart';
import '../lib/widgets/pending_sync_banner.dart';
import '../lib/widgets/undo_bar.dart';
import 'pump_until.dart';
import 'store_write_watch.dart';
import 'worst_case_layout.dart';

const _hint = 'Anything you log here is added to this day.';
const _loading = 'Loading…';
const _loadFailed = "Couldn't load this day's food.";
const _notLoaded = 'Not loaded';
const _offline = 'Offline — showing saved entries';
const _partial = 'Totals count only the food saved on this phone.';
const _unsent = "1 change hasn't synced";
const _savedHeading = 'Saved meals and recipes';

DateTime _noon(int daysAgo) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day - daysAgo, 12);
}

String _iso(int daysAgo) => isoDateOf(_noon(daysAgo));

class _OfflineFakeApi extends ApiClient {
  @override
  String? get userId => null;

  // Logging food needs health-data consent (decisions § 2514); these tests
  // are about the diary, so the runner has given it.
  @override
  Future<bool> fetchHealthDataConsented() async => true;
}

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  _FakePathProvider(this._tmp);
  final Directory _tmp;
  @override
  Future<String?> getApplicationDocumentsPath() async => _tmp.path;
  @override
  Future<String?> getApplicationSupportPath() async => _tmp.path;
  @override
  Future<String?> getTemporaryPath() async => _tmp.path;
}

class _ThrowingDeleteFoodStore extends LocalFoodStore {
  @override
  Future<void> deleteLocal(String id,
      {DeletePromise promise = DeletePromise.none}) async {
    throw StateError('disk full');
  }
}

class _Sync extends SettingsSyncService {
  _Sync(Preferences prefs) : super(preferences: prefs);

  SettingsService? _loaded;

  @override
  SettingsService? get service => _loaded;

  void load(Map<String, dynamic> bag) {
    _loaded = _Settings(bag);
    notifyListeners();
  }
}

class _Settings extends SettingsService {
  _Settings(this.values) : super(deviceId: 'test-device', platform: 'android');
  final Map<String, dynamic> values;

  @override
  T? effective<T>(String key, {T? fallback}) =>
      values.containsKey(key) ? values[key] as T? : fallback;
}

/// The app's documents folder, where the screen keeps saved meals and recipes.
late Directory _docs;

/// The entry files the store at `<documents>/[subdir]` has on disk: a row is
/// in the list before its file is written, so only this says a save landed.
List<String> _written(String subdir) {
  final dir = Directory('${_docs.path}/$subdir');
  if (!dir.existsSync()) return const [];
  return [
    for (final f in dir.listSync().whereType<File>())
      if (f.path.endsWith('.json') && !f.path.endsWith('index.json'))
        f.readAsStringSync(),
  ];
}

Future<LocalFoodStore> _initStore(LocalFoodStore store) async {
  final dir = Directory.systemTemp.createTempSync('nutrition_screen_');
  addTearDown(() => dir.deleteSync(recursive: true));
  await store.init(overrideDirectory: dir);
  return store;
}

/// Outlasts an open undo offer and a banner, and the writes they lead to.
Future<void> _finish(WidgetTester tester) async {
  await pumpUntilStoreWritesSettle(tester);
  await tester.pump();
  await tester.pump(const Duration(seconds: 9));
  await pumpUntilStoreWritesSettle(tester);
}

/// A test's body with a food store of its own, waited out at the end.
WidgetTesterCallback _diary(
        Future<void> Function(WidgetTester tester, LocalFoodStore store)
            body) =>
    (tester) async {
      await body(tester, await _initStore(LocalFoodStore()));
      await _finish(tester);
    };

Future<void> _eat(
  WidgetTester tester,
  LocalFoodStore store,
  String name, {
  String slot = 'breakfast',
  double? kcal = 350,
  int daysAgo = 0,
  double? sodiumMg,
  double? sugarG,
}) =>
    tester.runAsync(() => store.createLocal(
          mark: store.accountMark(),
          startedAt: daysAgo == 0 ? DateTime.now() : _noon(daysAgo),
          itemName: name,
          mealSlot: slot,
          calories: kcal,
          sodiumMg: sodiumMg,
          sugarG: sugarG,
        ));

Widget _app(
  ApiClient? api,
  LocalFoodStore store, {
  SettingsSyncService? settingsSync,
  Future<bool> Function()? loadPlatePhotoAvailable,
}) =>
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: NutritionScreen(
        api: api,
        store: store,
        settingsSync: settingsSync,
        loadPlatePhotoAvailable: loadPlatePhotoAvailable,
      ),
    );

Future<void> _openOffline(WidgetTester tester, LocalFoodStore store) async {
  await tester.pumpWidget(_app(_OfflineFakeApi(), store));
  await tester.pump();
}

/// Waits for today to be fully read, so what follows starts from settled.
Future<void> _openToday(
  WidgetTester tester,
  _DiaryApi api,
  LocalFoodStore store, {
  String headline = '2,560 kcal left',
}) async {
  await tester.pumpWidget(_app(api, store));
  await pumpUntil(
      tester,
      () =>
          tester.any(find.text(headline)) &&
          _picker(tester).knownDays.contains(_iso(27)),
      describe: "today's goal and the usual foods' days");
}

NutritionDayPicker _picker(WidgetTester tester) =>
    tester.widget(find.byType(NutritionDayPicker));

/// Reaches a day through the month, which works whatever weekday it is: the
/// week strip starts a new page on the first day of the week.
Future<void> _openDay(WidgetTester tester, int daysAgo) async {
  final from = parseIsoDate(_picker(tester).selected)!;
  final day = _noon(daysAgo);
  await tester.tap(find.byTooltip('Show the month'));
  await tester.pump();
  final back = (from.y - day.year) * 12 + from.m - day.month;
  for (var i = 0; i < back.abs(); i++) {
    await tester
        .tap(find.byTooltip(back > 0 ? 'Previous month' : 'Next month'));
    await tester.pump();
  }
  await tester.tap(find
      .descendant(
          of: find.byType(NutritionDayPicker), matching: find.text('${day.day}'))
      .hitTestable());
  await tester.pump();
  expect(_picker(tester).selected, _iso(daysAgo));
}

Finder _meal(String slot) => find.byWidgetPredicate(
    (w) => w is NutritionMealCard && w.slot == slot,
    description: 'the $slot card');

List<String> _foods(WidgetTester tester, String slot) => [
      for (final e in tester.widget<NutritionMealCard>(_meal(slot)).entries)
        e.itemName,
    ];

Finder _usual(String slot, String food) => find.ancestor(
      of: find.descendant(of: _meal(slot), matching: find.text(food)),
      matching: find.bySubtype<OutlinedButton>(),
    );

/// Every list below assumes nothing is waiting under the fold unbuilt.
void _expectWholePage(WidgetTester tester) {
  final position =
      tester.state<ScrollableState>(primaryScrollable()).position;
  expect(position.maxScrollExtent, 0,
      reason: 'part of the page is below the fold, where nothing is built');
}

/// Water is excluded: its own count is known, and may be 0.
void _expectNoZeroNorEmpty(WidgetTester tester) {
  _expectWholePage(tester);
  final water = find
      .descendant(
          of: find.byType(NutritionWaterCard), matching: find.byType(RichText))
      .evaluate()
      .toSet();
  final texts = [
    for (final e in find.byType(RichText).evaluate())
      if (!water.contains(e)) (e.widget as RichText).text.toPlainText(),
  ];
  expect(texts, isNotEmpty);
  expect(texts.where(RegExp(r'(?<!\d)0(?!\d)').hasMatch), isEmpty,
      reason: 'a day that is not known was counted as 0');
  // Nothing can be logged past today, so those days need no answer.
  final future = [
    for (var i = 1; i <= 42; i++) DateFormat('EEE, MMM d').format(_noon(-i)),
  ];
  expect([
    for (final e in find
        .bySemanticsLabel(RegExp('nothing logged', caseSensitive: false))
        .evaluate())
      if (e.widget case Semantics(properties: SemanticsProperties(:final label?)))
        if (!future.any((day) => label.startsWith('$day,'))) label,
  ], isEmpty);
}

/// Pulls to refresh and waits for the whole refresh, saved foods included.
Future<void> _refreshPage(WidgetTester tester,
    {Duration stuckFor = Duration.zero}) async {
  var done = false;
  unawaited(tester
      .widget<HubTabBody>(find.byType(HubTabBody))
      .onRefresh!()
      .whenComplete(() => done = true));
  await tester.pump();
  if (stuckFor > Duration.zero) {
    await pumpUntilStoreWritesSettle(tester);
    await tester.pump(stuckFor);
  }
  await pumpUntil(tester, () => done, describe: 'the refresh to end');
  await tester.pump();
}

Future<void> _openMacros(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('nutritionSummaryToggle')));
  await tester.pump();
  expect(find.text('Targets'), findsOneWidget);
}

/// Steps past a page transition. Never `pumpAndSettle` with an undo offer up:
/// its countdown animates until the offer has run out.
Future<void> _turnPage(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

/// Opens [food]'s form from its row and asks for the delete there.
Future<void> _tapDelete(WidgetTester tester, String food) async {
  await tester.tap(find.text(food));
  await _turnPage(tester);
  expect(find.byType(NutritionEditSheet), findsOneWidget);
  await tester.tap(find.text('Delete'));
  await _turnPage(tester);
}

/// Opens the page's ⋮ and picks [label].
Future<void> _pickFromMenu(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('hub-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pump();
}

Future<void> _pickFromMeal(
    WidgetTester tester, String meal, String label) async {
  await tester.tap(find.byTooltip('More for $meal'));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> _openLogFood(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('hub-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('nutritionMenuLogFood')));
  await _turnPage(tester);
}

Future<void> _addTo(WidgetTester tester, String meal) async {
  await tester.tap(find.byTooltip('Add food to $meal'));
  await _turnPage(tester);
  expect(find.byType(NutritionLogSheet), findsOneWidget);
}

Future<void> _closeForm(WidgetTester tester) async {
  await tester.tap(find.byType(CloseButton));
  await _turnPage(tester);
  expect(find.byType(NutritionLogSheet), findsNothing);
}

bool _enabled(WidgetTester tester, String tooltip) =>
    tester
        .widget<IconButton>(find.ancestor(
            of: find.byTooltip(tooltip), matching: find.byType(IconButton)))
        .onPressed !=
    null;

void main() {
  setUpAll(() => initializeDateFormatting());
  // Tall enough for the whole day, so nothing hides below the fold; the
  // worst-case runs and the scroll test set their own size.
  setUp(() {
    final view =
        TestWidgetsFlutterBinding.instance.platformDispatcher.implicitView!;
    view.physicalSize = const Size(800, 2600) * view.devicePixelRatio;
    SharedPreferences.setMockInitialValues({});
    _docs = Directory.systemTemp.createTempSync('nutrition_docs_');
    PathProviderPlatform.instance = _FakePathProvider(_docs);
  });
  tearDown(() {
    TestWidgetsFlutterBinding.instance.platformDispatcher.implicitView!
        .resetPhysicalSize();
    debugResetUndo();
    _docs.deleteSync(recursive: true);
  });

  group('diary day navigation', _diaryDayTests);
  group('usual foods', _usualFoodTests);
  group('saved meals and recipes', _savedFoodTests);
  group('a keep-alive tab that tracks reality', _livenessTests);
  group('water kept on the account', _serverWaterTests);

  // Issue #1374 TO-6 / TO-10: the day with a meal logged and the macros open,
  // walked at the worst case in every locale.
  worstCaseTestWidgets('Nutrition', (tester, locale) async {
    SharedPreferences.setMockInitialValues(
        {disclosureStorageKey('nutrition', null): '{"macros":true}'});
    final store = await _initStore(LocalFoodStore());
    await _eat(tester, store, 'Porridge with banana and honey', kcal: 2450);
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: NutritionScreen(api: _OfflineFakeApi(), store: store),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await walkScrollable(tester, primaryScrollable(), 'Nutrition');
    await _finish(tester);
  });

  worstCaseTestWidgets('Nutrition without its workouts',
      (tester, locale) async {
    final store = await _initStore(LocalFoodStore());
    final api = _DiaryApi(runDaysAgo: 0)..failActivities.add(_iso(0));
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: NutritionScreen(api: api, store: store),
    ));
    // The notice can start below the fold here, where it is not built.
    await pumpUntil(tester, () => api.profileReads > 0,
        describe: "the day's goal to be read");
    await tester.pump();
    await walkScrollable(
        tester, primaryScrollable(), 'Nutrition without its workouts');
    await _finish(tester);
  });

  // Issue #1594 TO-10. The card's own test covers overflow and 48 dp; this
  // keeps what only the page's width can break: a cut line, or one button
  // over the other.
  worstCaseTestWidgets('the water row on the page', (tester, locale) async {
    tester.view.physicalSize = const Size(320, 6000);
    SharedPreferences.setMockInitialValues(
        {'water_ml_anon_${waterDayKey(_iso(0))}': 6000});
    final l10n = l10nFor(locale);
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: NutritionScreen(
          api: _OfflineFakeApi(), store: await _initStore(LocalFoodStore())),
    ));
    await pumpUntil(
        tester, () => tester.any(find.text(l10n.nutritionWaterGoalReached)),
        describe: 'the goal, passed');
    for (final e in find
        .descendant(
            of: find.byKey(const Key('nutritionWaterHeader')),
            matching: find.byType(RichText))
        .evaluate()) {
      expect((e.renderObject! as RenderParagraph).didExceedMaxLines, isFalse,
          reason: 'cuts ${(e.widget as RichText).text.toPlainText()}');
    }
    Finder button(String tooltip) => find.ancestor(
        of: find.byTooltip(tooltip), matching: find.byType(IconButton));
    final add = button(l10n.nutritionWaterAdd);
    final remove = button(l10n.nutritionWaterRemove);
    for (final b in [add, remove]) {
      expect(tester.getSize(b).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(b).height, greaterThanOrEqualTo(48));
      expect(b.hitTestable(), findsOneWidget);
    }
    expect(tester.getRect(remove).overlaps(tester.getRect(add)), isFalse);
    await _finish(tester);
  });

  testWidgets('an empty today shows its four meals and calls nothing missing',
      _diary((tester, store) async {
    await _openOffline(tester, store);
    _expectWholePage(tester);
    expect([
      for (final c in tester
          .widgetList<NutritionMealCard>(find.byType(NutritionMealCard)))
        c.slot,
    ], mealSlots);
    expect(find.text('Water'), findsOneWidget);
    expect(find.text('0 kcal eaten'), findsOneWidget);
    expect(find.text(_hint), findsNothing);
    expect(find.text(_loadFailed), findsNothing);
    expect(find.text(_notLoaded), findsNothing);
    expect(find.text(_loading), findsNothing);
    expect(_picker(tester).selected, _iso(0));
    expect(_picker(tester).latest, _iso(0));
  }));

  testWidgets(
      'the photo action opens the plate-photo logger when the deploy offers it',
      _diary((tester, store) async {
    await tester.pumpWidget(_app(_DiaryApi(), store,
        loadPlatePhotoAvailable: () async => true));
    await tester.pump();
    await tester.pump();
    await _pickFromMenu(tester, 'Log from a photo');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('Take or choose a photo of your meal'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('plate-photo-camera')), findsOneWidget);
  }));

  testWidgets(
      'an earlier yes does not open the logger when the account cannot '
      'be asked', _diary((tester, store) async {
    await tester.pumpWidget(_app(_DiaryApi()..failProfile = true, store,
        loadPlatePhotoAvailable: () async => true));
    await tester.pump();
    await tester.pump();
    await _pickFromMenu(tester, 'Log from a photo');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('plate-photo-camera')), findsNothing);
    expect(
        find.text("Logging from a photo isn't available right now. "
            'Add the meal by hand.'),
        findsOneWidget);
  }));

  testWidgets('no photo action when the deploy does not offer the logger',
      _diary((tester, store) async {
    await tester.pumpWidget(_app(_OfflineFakeApi(), store,
        loadPlatePhotoAvailable: () async => false));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byKey(const Key('hub-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('nutritionMenuLogFood')), findsOneWidget);
    expect(find.byType(PopupMenuItem<int>), findsOneWidget);
  }));

  testWidgets(
      'a signed-in runner is not asked for body metrics until a read '
      'says there are none', _diary((tester, store) async {
    final prefs = Preferences();
    await prefs.init();
    registerActivePreferences(prefs);
    addTearDown(resetActivePreferencesForTest);
    final prompt =
        find.text(lookupAppLocalizations(const Locale('en')).nutritionNoTargets);
    Widget page(ApiClient api) =>
        KeyedSubtree(key: ValueKey(api), child: _app(api, store));

    final loading = _SlowFoodApi(hold: true);
    await tester.pumpWidget(page(loading));
    await tester.pump();
    expect(find.text(_loading), findsWidgets);
    expect(prompt, findsNothing, reason: 'still loading');
    loading.gate.complete();
    await pumpUntil(tester, () => tester.any(find.text(_loadFailed)),
        describe: 'the read to fail');
    expect(prompt, findsNothing, reason: 'offline');

    await tester.pumpWidget(page(_NoMetricsApi()));
    await pumpUntil(tester, () => tester.any(prompt),
        describe: 'the prompt, once the read says nothing is set');
  }));

  testWidgets('targets-unset state offers a route to Body metrics, not the web',
      _diary((tester, store) async {
    // The copy used to tell mobile users to go and fill their body metrics
    // in on the WEB app, three taps after SettingsBodyMetricsScreen shipped
    // here. The empty state is now the way in.
    final prefs = Preferences();
    await prefs.init();
    registerActivePreferences(prefs);
    addTearDown(resetActivePreferencesForTest);
    await _openOffline(tester, store);
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.nutritionNoTargets), findsOneWidget);

    await tester.tap(find.text(l10n.nutritionAddBodyMetrics));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsBodyMetricsScreen), findsOneWidget);
  }));

  testWidgets('a logged meal shows under its slot with calories',
      _diary((tester, store) async {
    await _eat(tester, store, 'Oats');
    await _openOffline(tester, store);
    expect(find.descendant(of: _meal('breakfast'), matching: find.text('Oats')),
        findsOneWidget);
    expect(find.descendant(of: _meal('breakfast'), matching: find.text('350')),
        findsOneWidget);
    expect(
        find.descendant(of: _meal('breakfast'), matching: find.text('350 kcal')),
        findsOneWidget);
    expect(find.text('350 kcal eaten'), findsOneWidget);
    expect(find.text('Oats'), findsOneWidget, reason: 'in no other meal');
  }));

  // Issue #666 U8, mobile half: the food entry is the app's most frequently
  // deleted row and is re-typed in seconds, so it dropped its confirm for a
  // deferred, undoable delete (decisions § 514).
  testWidgets('deleting an entry offers Undo and does NOT touch the store',
      _diary((tester, store) async {
    await _eat(tester, store, 'Oats');
    await _openOffline(tester, store);
    await _tapDelete(tester, 'Oats');

    expect(find.byType(AlertDialog), findsNothing,
        reason: 'confirm and undo are alternatives, not partners');
    expect(find.text('Oats'), findsNothing, reason: 'it leaves the list now');
    expect(find.text('0 kcal eaten'), findsOneWidget);
    expect(find.text('Oats removed'), findsOneWidget);
    expect(store.rows.length, 1,
        reason: 'nothing is destroyed while undo is on offer');
  }));

  testWidgets('Undo puts the entry back with its stored row untouched',
      _diary((tester, store) async {
    await _eat(tester, store, 'Oats');
    final before = Map<String, dynamic>.from(store.rows.single);
    await _openOffline(tester, store);
    await _tapDelete(tester, 'Oats');
    await tester.tap(find.text('Undo'));
    await tester.pump();

    expect(find.text('Oats'), findsOneWidget);
    expect(store.rows.single, before,
        reason: 'the row comes back byte-identical — it never left');
    await _finish(tester);
    expect(store.rows.length, 1);
  }));

  testWidgets('the window closing commits the delete for real',
      _diary((tester, store) async {
    await _eat(tester, store, 'Oats');
    await _openOffline(tester, store);
    await _tapDelete(tester, 'Oats');
    await _finish(tester);
    expect(store.rows, isEmpty);
    expect(find.text('Oats'), findsNothing);
  }));

  testWidgets('with Recently deleted on, the food goes there and says so',
      _diary((tester, store) async {
    addTearDown(() => recentlyDeletedSwitch.debugSet(null, null));
    recentlyDeletedSwitch.debugSet('u1', true);
    final api = _DiaryApi()
      ..trashOn = true
      ..serve('u1', 'oats', 'Oats');
    await _openToday(tester, api, store, headline: '2,210 kcal left');
    await _tapDelete(tester, 'Oats');
    expect(api.trashed, isEmpty, reason: 'nothing moves while undo is offered');

    await tester.pump(const Duration(seconds: 9));
    await pumpUntil(tester, () => api.trashed.isNotEmpty,
        describe: 'the food to move');
    await pumpUntil(
        tester,
        () => tester.any(
            find.text('Oats is deleted. You can restore it for 28 days.')),
        describe: 'the page to say where it went');
    expect(api.deleted, isEmpty);
  }));

  testWidgets(
      'food the bar offered to delete for good or keep comes back when the '
      'trash has gone', _diary((tester, store) async {
    addTearDown(() => recentlyDeletedSwitch.debugSet(null, null));
    recentlyDeletedSwitch.debugSet('u1', true);
    final api = _DiaryApi()..serve('u1', 'oats', 'Oats');
    await _openToday(tester, api, store, headline: '2,210 kcal left');
    await _tapDelete(tester, 'Oats');
    expect(find.text('Delete for good'), findsOneWidget);
    expect(find.text('Oats'), findsNothing);
    await tester.pump(const Duration(seconds: 9));
    await pumpUntil(tester, () => tester.any(find.text('Oats')),
        describe: 'the food to be back on the page');
    expect(api.deleted, isEmpty);
    expect(store.hasPending, isFalse);
  }));

  testWidgets('Delete for good asks first, then skips the trash',
      _diary((tester, store) async {
    addTearDown(() => recentlyDeletedSwitch.debugSet(null, null));
    recentlyDeletedSwitch.debugSet('u1', true);
    final api = _DiaryApi()
      ..trashOn = true
      ..serve('u1', 'oats', 'Oats');
    await _openToday(tester, api, store, headline: '2,210 kcal left');
    await _tapDelete(tester, 'Oats');
    await tester.tap(find.text('Delete for good'));
    await _turnPage(tester);
    expect(api.deleted, isEmpty);
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.text('Delete for good')));
    await _turnPage(tester);
    await pumpUntil(tester, () => api.deleted.isNotEmpty,
        describe: 'the food to go');
    expect(api.erased, ['oats']);
    expect(api.trashed, isEmpty);
  }));

  testWidgets('with the switch off, Undo is the only offer',
      _diary((tester, store) async {
    final api = _DiaryApi()..serve('u1', 'oats', 'Oats');
    await _openToday(tester, api, store, headline: '2,210 kcal left');
    await _tapDelete(tester, 'Oats');
    expect(find.text('Undo'), findsOneWidget);
    expect(find.text('Delete for good'), findsNothing);
    await tester.pump(const Duration(seconds: 9));
    await pumpUntil(tester, () => api.deleted.isNotEmpty,
        describe: 'the food to go');
    expect(find.textContaining('restore'), findsNothing);
  }));

  testWidgets('a failed commit restores the entry and surfaces a banner',
      (tester) async {
    final store = await _initStore(_ThrowingDeleteFoodStore());
    await _eat(tester, store, 'Oats');
    await _openOffline(tester, store);
    await _tapDelete(tester, 'Oats');
    expect(find.text('Oats'), findsNothing);

    // Let the window close so the commit runs and throws.
    await tester.pump(const Duration(seconds: 9));
    await tester.pump();

    // A list must never claim a row is gone while the store still holds it.
    expect(find.text('Oats'), findsOneWidget);
    expect(find.textContaining("Couldn’t delete the entry"), findsOneWidget);
    await _finish(tester);
  });

  testWidgets('an edit changes the totals, and a new meal moves the food',
      _diary((tester, store) async {
    final api = _DiaryApi()..serve('u1', 'oats', 'Oats');
    await _openToday(tester, api, store, headline: '2,210 kcal left');
    await tester.tap(find.text('Oats'));
    await _turnPage(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Calories'), '500');
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dinner').hitTestable().last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await pumpUntil(tester, () => api.updated.isNotEmpty,
        describe: 'the edit to reach the account');
    await _turnPage(tester);

    expect(api.updated, ['oats']);
    expect(_foods(tester, 'breakfast'), isEmpty);
    expect(_foods(tester, 'dinner'), ['Oats']);
    expect(find.text('2,060 kcal left'), findsOneWidget);
    expect(find.descendant(of: _meal('dinner'), matching: find.text('500 kcal')),
        findsOneWidget);
    expect(_picker(tester).caloriesByDay[_iso(0)], 500);
  }));

  // #501: each autofocus name-entry dialog must release focus on dismissal so
  // a later plain delete confirmation (which has no text field) can't resurface
  // the soft keyboard. The keyboard resurface is a platform-IME behaviour the
  // widget-test harness can't simulate (focus restoration already moves primary
  // focus off the disposed TextField), so this source-level guard pins the fix
  // at its root — both dialogs unfocus after their showDialog await.
  test('#501: every autofocus name dialog unfocuses on dismissal', () {
    final src = File('lib/nutrition_saved_foods.dart').readAsStringSync();
    final autofocusCount = 'autofocus: true'.allMatches(src).length;
    final unfocusCount =
        'FocusManager.instance.primaryFocus?.unfocus();'.allMatches(src).length;
    expect(autofocusCount, greaterThanOrEqualTo(1),
        reason: 'the name dialogs have moved; point this guard at them');
    expect(
      unfocusCount,
      greaterThanOrEqualTo(autofocusCount),
      reason:
          'each of the $autofocusCount autofocus TextField dialogs must release '
          'focus on dismissal (found $unfocusCount unfocus calls) — see #501',
    );
  });

  testWidgets('name dialog dismiss releases focus before the delete affordance',
      _diary((tester, store) async {
    await _eat(tester, store, 'Oats');
    await _openOffline(tester, store);

    await _pickFromMeal(tester, 'Breakfast', 'Save as a meal');
    expect(find.byType(TextField), findsWidgets);
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);
    expect(FocusManager.instance.primaryFocus?.context?.widget,
        isNot(isA<EditableText>()));

    // The field-less surfaces that follow a dismissed name dialog must not
    // bring the keyboard back.
    await _tapDelete(tester, 'Oats');
    expect(find.text('Oats removed'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
  }));

  // The extended-nutrient day roll-up (web parity, decisions §616). The
  // coverage contract is the point of the section, not decoration: a nutrient
  // no entry reported is absent rather than shown as a zero, and a total only
  // some entries reported is prefixed "at least" with its `remaining` withheld.
  testWidgets('the nutrients section self-hides when nothing reports one',
      _diary((tester, store) async {
    await _eat(tester, store, 'Oats');
    await _openOffline(tester, store);
    _expectWholePage(tester);
    expect(find.text('Nutrients and trends'), findsOneWidget);
    expect(find.text('Nutrients'), findsNothing);
    expect(find.text('Sodium'), findsNothing);
  }));

  testWidgets('a fully-covered nutrient renders its total flat',
      _diary((tester, store) async {
    await _eat(tester, store, 'Soup', slot: 'lunch', sodiumMg: 650);
    await _openOffline(tester, store);
    _expectWholePage(tester);
    expect(find.text('Nutrients'), findsOneWidget);
    expect(find.text('Sodium'), findsOneWidget);
    // No body metrics here, so only the flat sodium ceiling resolves.
    expect(find.text('650 / 2300 mg'), findsOneWidget);
    expect(find.text('1650 mg left'), findsOneWidget);
    expect(find.textContaining('at least'), findsNothing);
    // A nutrient no entry reported is absent, not a zero row.
    expect(find.text('Fiber'), findsNothing);
  }));

  testWidgets('partial coverage says "at least" and withholds remaining',
      _diary((tester, store) async {
    await _eat(tester, store, 'Soup', slot: 'lunch', sodiumMg: 650);
    await _eat(tester, store, 'Mystery bar', slot: 'snack', kcal: 180);
    await _openOffline(tester, store);
    _expectWholePage(tester);
    expect(find.text('at least 650 / 2300 mg'), findsOneWidget);
    expect(find.text('1650 mg left'), findsNothing,
        reason: 'the unreported entry could have consumed all the headroom');
    expect(find.text('No daily target'), findsNothing);
  }));

  testWidgets('an ungraded nutrient reports its total and says so',
      _diary((tester, store) async {
    await _eat(tester, store, 'Yoghurt', slot: 'snack', sugarG: 12.5);
    await _openOffline(tester, store);
    expect(find.text('Sugar'), findsOneWidget);
    expect(find.text('12.5 g'), findsOneWidget);
    expect(find.text('No daily target'), findsOneWidget);
  }));

  testWidgets('water moves by a 250 ml glass, counted in litres',
      _diary((tester, store) async {
    await _openOffline(tester, store);
    // Offline (no body weight) → flat 2 L goal, nothing drunk yet.
    expect(find.text('0 / 2 L'), findsOneWidget);
    await tester.tap(find.byTooltip('Add water'));
    await pumpUntil(tester, () => tester.any(find.text('0.25 / 2 L')),
        describe: 'the water count to reach one glass');
    await tester.tap(find.byTooltip('Remove water'));
    await pumpUntil(tester, () => tester.any(find.text('0 / 2 L')),
        describe: 'the glass to be taken off');
  }));

  testWidgets('the page stays put when a food is added or removed',
      _diary((tester, store) async {
    for (final daysAgo in [1, 2]) {
      await _eat(tester, store, 'Rice', slot: 'dinner', daysAgo: daysAgo);
    }
    tester.view.physicalSize =
        const Size(800, 560) * tester.view.devicePixelRatio;
    await _openOffline(tester, store);
    await tester.dragFrom(const Offset(400, 500), const Offset(0, -250));
    await tester.pumpAndSettle();
    double top() => tester.getTopLeft(_meal('dinner')).dy;
    final before = top();
    expect(
        tester
            .state<ScrollableState>(primaryScrollable())
            .position
            .pixels,
        greaterThan(50));

    await tester.tap(_usual('dinner', 'Rice').hitTestable());
    await pumpUntil(tester, () => _foods(tester, 'dinner').isNotEmpty,
        describe: 'the food to be logged');
    expect(top(), before);

    await tester.tap(find
        .descendant(of: _meal('dinner'), matching: find.text('Rice'))
        .hitTestable()
        .last);
    await _turnPage(tester);
    await tester.tap(find.text('Delete'));
    await _turnPage(tester);
    expect(_foods(tester, 'dinner'), isEmpty);
    expect(top(), before);
  }));
}

/// The load-bearing half is that back-filled logging stamps the VIEWED day —
/// a picker that lets a runner review yesterday but silently logs to today
/// would be worse than no picker at all.
void _diaryDayTests() {
  testWidgets('an entry dated tomorrow opens tomorrow, and no day past it',
      _diary((tester, store) async {
    await _eat(tester, store, 'Race breakfast', daysAgo: -1);
    await _openOffline(tester, store);
    expect(_foods(tester, 'breakfast'), isEmpty);
    expect(_picker(tester).latest, _iso(-1));
    await _openDay(tester, -1);
    expect(_foods(tester, 'breakfast'), ['Race breakfast']);
  }));

  testWidgets('an earlier day shows its own entries and the hint, and Today '
      'returns', _diary((tester, store) async {
    await _eat(tester, store, 'Leftovers', slot: 'dinner', daysAgo: 1);
    await _eat(tester, store, 'Oats');
    await _openOffline(tester, store);
    expect(find.text('Oats'), findsOneWidget);
    expect(find.text('Leftovers'), findsNothing);

    await _openDay(tester, 1);
    expect(find.text('Leftovers'), findsOneWidget);
    expect(find.text('Oats'), findsNothing);
    expect(find.text(_hint), findsOneWidget);

    await tester.tap(find.text('Today'));
    await tester.pump();
    expect(_picker(tester).selected, _iso(0));
    expect(find.text('Oats'), findsOneWidget);
    expect(find.text('Leftovers'), findsNothing);
    expect(find.text(_hint), findsNothing);
  }));

  testWidgets('a past day with nothing logged is empty, not missing',
      _diary((tester, store) async {
    final handle = tester.ensureSemantics();
    await _openOffline(tester, store);
    await _openDay(tester, 1);
    expect(find.text('0 kcal eaten'), findsOneWidget);
    expect(find.text(_notLoaded), findsNothing);
    expect(find.text(_loadFailed), findsNothing);
    expect(find.bySemanticsLabel(RegExp('nothing logged')), findsWidgets);
    handle.dispose();
  }));

  testWidgets('a day still loading is not called empty, nor counted as 0',
      _diary((tester, store) async {
    final handle = tester.ensureSemantics();
    final api = _DiaryApi();
    await _openToday(tester, api, store);
    await _openMacros(tester);
    final hold = Completer<void>();
    for (var i = 28; i <= 100; i++) {
      api.heldFood[_iso(i)] = hold;
    }
    await _openDay(tester, 40);
    await tester.pump();
    expect(find.text(_loading), findsNWidgets(5),
        reason: 'the summary and the four meals');
    expect(find.text(_loadFailed), findsNothing);
    _expectNoZeroNorEmpty(tester);

    hold.complete();
    await pumpUntil(tester, () => tester.any(find.text('2,560 kcal left')),
        describe: 'the day to be counted once the account answered');
    expect(find.text(_loading), findsNothing);
    expect(find.bySemanticsLabel(RegExp('nothing logged')), findsWidgets);
    handle.dispose();
  }));

  testWidgets('a day that could not be read says so, and Retry reads it',
      _diary((tester, store) async {
    final handle = tester.ensureSemantics();
    final api = _DiaryApi();
    await _openToday(tester, api, store);
    await _openMacros(tester);
    api.failFood = true;
    await _openDay(tester, 40);
    await pumpUntil(tester, () => tester.any(find.text(_loadFailed)),
        describe: 'the failed read to show');
    expect(find.text(_notLoaded), findsNWidgets(4));
    _expectNoZeroNorEmpty(tester);
    expect(_enabled(tester, 'Add food to Lunch'), isTrue);

    api.failFood = false;
    await tester.tap(find.text('Retry'));
    await pumpUntil(tester, () => tester.any(find.text('2,560 kcal left')),
        describe: 'the retried read to answer');
    expect(find.text(_loadFailed), findsNothing);
    expect(find.text(_notLoaded), findsNothing);
    expect(find.text('Retry'), findsNothing);
    expect(find.bySemanticsLabel(RegExp('nothing logged')), findsWidgets);
    handle.dispose();
  }));

  testWidgets('a day that fails to load is said once, and again when Retry '
      'fails', _diary((tester, store) async {
    final api = _DiaryApi();
    await _openToday(tester, api, store);
    int said() => tester
        .takeAnnouncements()
        .where((a) => a.message == _loadFailed)
        .length;
    Future<void> failed() => pumpUntil(
        tester, () => tester.any(find.text(_notLoaded)),
        describe: 'the failed read to show');
    expect(said(), 0);
    api.failFood = true;
    await _openDay(tester, 40);
    await failed();
    expect(said(), 1);

    // The picker asks again for the viewed day as its months slide.
    final reads = api.failedFoodReads;
    _picker(tester).onRangeShown!((from: _iso(75), to: _iso(70)));
    await pumpUntil(tester, () => api.failedFoodReads >= reads + 2,
        describe: 'the day to fail again');
    await failed();
    expect(said(), 0, reason: 'nobody asked for that read');

    await tester.tap(find.text('Retry'));
    await tester.pump();
    await failed();
    expect(said(), 1);
  }));

  testWidgets('a failure for a day already left is not said',
      _diary((tester, store) async {
    final api = _DiaryApi();
    await _openToday(tester, api, store);
    final hold = api.heldFood[_iso(40)] = Completer<void>();
    await _openDay(tester, 40);
    await _openDay(tester, 0);
    tester.takeAnnouncements();
    hold.completeError(StateError('offline'));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(_picker(tester).knownDays, isNot(contains(_iso(40))));
    expect(tester.takeAnnouncements().map((a) => a.message),
        isNot(contains(_loadFailed)));
  }));

  testWidgets('a day already read stays readable when a later read fails',
      _diary((tester, store) async {
    final api = _DiaryApi();
    await _openToday(tester, api, store);
    api.failFood = true;
    await _openDay(tester, 1);
    unawaited(
        tester.widget<HubTabBody>(find.byType(HubTabBody)).onRefresh!());
    await pumpUntil(tester, () => tester.any(find.text(_offline)),
        describe: 'the failed read to land');
    expect(api.failedFoodReads, greaterThan(0));
    expect(find.text('2,560 kcal left'), findsOneWidget,
        reason: "today's read covered the week up to today");
    expect(find.text(_loadFailed), findsNothing);
    expect(find.text(_notLoaded), findsNothing);
  }));

  testWidgets(
      'rows held on the phone show while a day loads and when it fails',
      _diary((tester, store) async {
    final api = _DiaryApi();
    final hold = api.heldFood[_iso(0)] = Completer<void>();
    await _eat(tester, store, 'Leftovers', slot: 'dinner', kcal: 700);
    await tester.pumpWidget(_app(api, store));
    await tester.pump();
    expect(find.text('Leftovers'), findsOneWidget);
    expect(find.text('700 kcal eaten'), findsOneWidget);
    expect(find.text(_loading), findsNWidgets(4));
    expect(find.text(_loadFailed), findsNothing);

    api.failFood = true;
    hold.complete();
    await pumpUntil(tester, () => tester.any(find.text(_loadFailed)),
        describe: 'the failed read to show');
    expect(find.text('Leftovers'), findsOneWidget);
    expect(find.text('700 kcal eaten'), findsOneWidget);
    expect(find.text(_notLoaded), findsNWidgets(4));
    expect(find.text('Retry'), findsOneWidget);
    expect(
        tester.getTopLeft(find.text(_loadFailed)).dy <
            tester.getTopLeft(find.text('Leftovers')).dy,
        isTrue);
  }));

  testWidgets("a day held only in part does not pass for the whole day's total",
      _diary((tester, store) async {
    final api = _DiaryApi();
    await _eat(tester, store, 'Leftovers',
        slot: 'dinner', kcal: 700, daysAgo: 40);
    await _openToday(tester, api, store);
    expect(find.text(_partial), findsNothing);

    final hold = api.heldFood[_iso(40)] = Completer<void>();
    await _openDay(tester, 40);
    await tester.pump();
    expect(find.text(_partial), findsOneWidget);
    expect(find.text('700 kcal eaten'), findsOneWidget);
    expect(find.textContaining('kcal left'), findsNothing);

    hold.complete();
    await pumpUntil(tester, () => tester.any(find.text('1,860 kcal left')),
        describe: 'the whole day, once the account answered');
    expect(find.text(_partial), findsNothing);
  }));

  testWidgets("a new day does not borrow the last one's goal while it loads",
      _diary((tester, store) async {
    final api = _DiaryApi(runDaysAgo: 0);
    await _openToday(tester, api, store, headline: '3,285 kcal left');
    await _openMacros(tester);
    expect(find.text('0 / 3,285 kcal'), findsOneWidget);
    expect(find.text('Goal 2,560 + 725 kcal burned today'), findsOneWidget);
    final hold = api.heldDayWorkouts[_iso(1)] = Completer<void>();
    await _openDay(tester, 1);
    await tester.pump();
    expect(find.textContaining('3,285'), findsNothing);
    expect(find.textContaining('725 kcal burned'), findsNothing);

    hold.complete();
    await pumpUntil(tester, () => tester.any(find.text('0 / 2,560 kcal')),
        describe: "yesterday's own goal");
  }));

  testWidgets('an answer for a day already left does not replace this one',
      _diary((tester, store) async {
    final api = _DiaryApi(runDaysAgo: 0);
    final late = api.heldDayWorkouts[_iso(0)] = Completer<void>();
    await tester.pumpWidget(_app(api, store));
    await pumpUntil(tester, () => api.dayWorkoutReads.contains(_iso(0)),
        describe: "today's workouts to be asked for");
    await _openDay(tester, 1);
    await pumpUntil(tester, () => tester.any(find.text('2,560 kcal left')),
        describe: "yesterday's goal");
    late.complete();
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(find.text('2,560 kcal left'), findsOneWidget);
    expect(find.textContaining('3,285'), findsNothing);
  }));

  testWidgets('a failure for a day already left does not mark this one offline',
      _diary((tester, store) async {
    final api = _DiaryApi();
    final late = api.heldFood[_iso(0)] = Completer<void>();
    await tester.pumpWidget(_app(api, store));
    // Outside the week today's read covers, so this day has its own answer.
    await pumpUntil(tester, () => _picker(tester).knownDays.contains(_iso(14)),
        describe: 'the earlier weeks to be read');
    await _openDay(tester, 14);
    await pumpUntil(tester, () => tester.any(find.text('2,560 kcal left')),
        describe: "that day's goal");
    late.completeError(StateError('offline'));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(_picker(tester).knownDays, isNot(contains(_iso(0))),
        reason: 'the late read did fail');
    expect(find.text(_offline), findsNothing);
    expect(find.text('2,560 kcal left'), findsOneWidget);
  }));

  testWidgets("each day's own workouts raise its goal, on the page and in the "
      'picker', _diary((tester, store) async {
    final api = _DiaryApi(runDaysAgo: 1);
    await _openToday(tester, api, store);
    expect(_picker(tester).goals[_iso(0)], 2560);
    expect(_picker(tester).goals[_iso(1)], 3285);
    await _openMacros(tester);
    await _openDay(tester, 1);
    await pumpUntil(
        tester,
        () => tester
            .any(find.text('Goal 2,560 + 725 kcal burned that day')),
        describe: "yesterday's run to be added to its goal");
    expect(find.text('3,285 kcal left'), findsOneWidget);
  }));

  testWidgets('a goal missing its workouts says so, and Retry adds them',
      _diary((tester, store) async {
    const missing = "Couldn't load this day's workouts. "
        "Your calorie and water goals don't count them.";
    final api = _DiaryApi(runDaysAgo: 0)..failActivities.add(_iso(0));
    await _openToday(tester, api, store);
    expect(find.text(missing), findsOneWidget);
    expect(find.text(_loadFailed), findsNothing,
        reason: 'the food read answered');

    await _openDay(tester, 1);
    await pumpUntil(tester, () => tester.any(find.text('2,560 kcal left')),
        describe: "yesterday's goal");
    expect(find.text(missing), findsNothing,
        reason: "yesterday's workouts were read, and there were none");

    await tester.tap(find.text('Today'));
    await pumpUntil(tester, () => tester.any(find.text(missing)),
        describe: "today's workouts to fail again");
    api.failActivities.clear();
    await tester.tap(find.text('Retry'));
    await pumpUntil(tester, () => tester.any(find.text('3,285 kcal left')),
        describe: "the retried read to add today's run");
    expect(find.text(missing), findsNothing);
    expect(_picker(tester).goals[_iso(0)], 3285);
  }));

  testWidgets('a workout that reaches the account, or leaves it, moves the '
      'goal without a pull', _diary((tester, store) async {
    final dir = Directory.systemTemp.createTempSync('nutrition_runs_');
    final runs = LocalRunStore();
    await tester.runAsync(() => runs.init(overrideDirectory: dir));
    LocalRunStore.app = runs;
    addTearDown(() {
      LocalRunStore.app = null;
      dir.deleteSync(recursive: true);
    });
    Run run(String id, {String? title}) => Run(
          id: id,
          startedAt: _noon(0),
          duration: const Duration(minutes: 50),
          distanceMetres: 10000,
          track: const [],
          source: RunSource.app,
          metadata: {'title': ?title},
        );
    Future<void> quiet() async {
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      await tester.pump();
    }

    final api = _DiaryApi();
    await _openToday(tester, api, store);
    await _refreshPage(tester);
    final profileReads = api.profileReads;
    final foodReads = api.foodReads.length;
    api.workoutReads.clear();

    await tester.runAsync(() => runs.save(run('r1')));
    await quiet();
    expect(api.workoutReads, isEmpty, reason: 'the account has no such run');

    // Sent, then pulled back with others, as one sync does.
    api.runDaysAgo = 0;
    await tester.runAsync(() async {
      await runs.markSynced('r1');
      await runs.saveManyFromRemote([run('r1', title: 'Lunch run')]);
    });
    await quiet();
    await pumpUntil(tester, () => tester.any(find.text('3,285 kcal left')),
        describe: 'the run to raise the goal');
    expect(_picker(tester).goals[_iso(0)], 3285);
    expect(api.workoutReads, [
      [_iso(0)]
    ]);

    await tester.runAsync(
        () => runs.saveFromRemote(run('r1', title: 'Renamed on web')));
    await quiet();
    expect(api.workoutReads, hasLength(1), reason: 'a name burns nothing');

    api.runDaysAgo = 300;
    await tester.runAsync(() => runs.delete('r1'));
    await quiet();
    await pumpUntil(tester, () => tester.any(find.text('2,560 kcal left')),
        describe: 'the deleted run to leave the goal');
    expect(api.workoutReads, hasLength(2));
    expect(api.profileReads, profileReads);
    expect(api.foodReads, hasLength(foodReads));
  }));

  testWidgets("one account's goal and read days do not stand for the next's",
      _diary((tester, store) async {
    final handle = tester.ensureSemantics();
    final api = _DiaryApi(runDaysAgo: 0);
    await _openToday(tester, api, store, headline: '3,285 kcal left');

    api.failFood = true;
    api.switchTo(null);
    await tester.pump();
    api.switchTo('u2');
    await pumpUntil(tester, () => tester.any(find.text(_loadFailed)),
        describe: "the second account's own read to fail");
    expect(find.textContaining('3,285'), findsNothing);
    expect(find.text(_notLoaded), findsNWidgets(4));
    expect(_picker(tester).knownDays, isEmpty);
    _expectNoZeroNorEmpty(tester);
    handle.dispose();
  }));

  testWidgets('a read the last account left in flight answers nothing here',
      _diary((tester, store) async {
    final api = _DiaryApi(runDaysAgo: 0)..serve('u1', 'theirs', 'Theirs');
    final late = api.heldFood[_iso(0)] = Completer<void>();
    await tester.pumpWidget(_app(api, store));
    await tester.pump();
    final next = api.heldFood[_iso(0)] = Completer<void>();
    api.switchTo('u2');
    await tester.pump();
    late.complete();
    await tester.pump();
    await pumpUntilStoreWritesSettle(tester);
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    expect(store.rows, isEmpty);
    expect(find.text(_loading), findsNWidgets(5));
    expect(_picker(tester).knownDays, isNot(contains(_iso(0))));

    next.complete();
    await pumpUntil(tester, () => tester.any(find.text('3,285 kcal left')),
        describe: "the new account's own goal");
    expect(find.text('Theirs'), findsNothing);
  }));

  testWidgets('the water count is per viewed day, not one shared counter',
      _diary((tester, store) async {
    await _openOffline(tester, store);
    await tester.tap(find.byTooltip('Add water'));
    await pumpUntil(tester, () => tester.any(find.text('0.25 / 2 L')),
        describe: "today's water count to reach one glass");
    await _openDay(tester, 1);
    await pumpUntil(tester, () => tester.any(find.text('0 / 2 L')),
        describe: "the previous day's own water count to load");
    await tester.tap(find.text('Today'));
    await pumpUntil(tester, () => tester.any(find.text('0.25 / 2 L')),
        describe: "today's own count again");
  }));

  testWidgets('the composer opened on a past day is titled with that day',
      _diary((tester, store) async {
    await _openOffline(tester, store);
    await _openDay(tester, 1);
    await _openLogFood(tester);
    expect(find.byType(NutritionLogSheet), findsOneWidget);
    // Not the plain "Log food" title the today path uses.
    expect(find.text('Log food'), findsNothing);
  }));

  testWidgets('a food added on an old day lands on that day, in that meal',
      _diary((tester, store) async {
    await _eat(tester, store, 'Oats');
    await _openOffline(tester, store);
    await _openDay(tester, 40);
    await _addTo(tester, 'Dinner');
    await tester.tap(find.byTooltip('Add Oats to Dinner'));
    await pumpUntil(tester, () => store.rows.length == 2,
        describe: 'the food to be logged');
    await pumpUntilStoreWritesSettle(tester);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Done'));
    await _turnPage(tester);

    expect(_picker(tester).selected, _iso(40));
    expect(_foods(tester, 'dinner'), ['Oats']);
    expect(_foods(tester, 'breakfast'), isEmpty);
    expect([
      for (final r in store.rows)
        (isoDateOf(DateTime.parse(r['started_at'] as String)), r['meal_slot']),
    ], unorderedEquals([(_iso(0), 'breakfast'), (_iso(40), 'dinner')]));
    expect(_picker(tester).caloriesByDay[_iso(40)], 350);
  }));

  testWidgets('See details opens that meal on the viewed day',
      _diary((tester, store) async {
    await _eat(tester, store, 'Leftovers', slot: 'dinner', daysAgo: 1);
    await _eat(tester, store, 'Rice', slot: 'dinner');
    await _openOffline(tester, store);
    await _openDay(tester, 1);
    await _pickFromMeal(tester, 'Dinner', 'See details');
    final detail = tester.widget<NutritionMealDetailScreen>(
        find.byType(NutritionMealDetailScreen));
    expect(isoDateOf(detail.day), _iso(1));
    expect(detail.slot, 'dinner');
    expect(find.text('Leftovers'), findsOneWidget);
    expect(find.text('Rice'), findsNothing);
  }));
}

void _usualFoodTests() {
  Set<String> ids(LocalFoodStore store) =>
      {for (final r in store.rows) r['id'] as String};

  _DiaryApi usualOats() => _DiaryApi()
    ..serve('u1', 'oats1', 'Oats', daysAgo: 1)
    ..serve('u1', 'oats2', 'Oats', daysAgo: 2);

  testWidgets('one tap logs it to the viewed day and sends it at once, and Undo '
      'removes only that entry, here and on the account',
      _diary((tester, store) async {
    final api = usualOats();
    await _openToday(tester, api, store);
    expect(_usual('breakfast', 'Oats'), findsOneWidget);
    expect(_usual('lunch', 'Oats'), findsNothing);
    final before = ids(store);

    await tester.tap(_usual('breakfast', 'Oats'));
    await pumpUntil(tester, () => tester.any(find.text('Oats added')),
        describe: 'the undo offer');
    expect(_foods(tester, 'breakfast'), ['Oats']);
    expect(find.text('2,210 kcal left'), findsOneWidget);
    final added = store.rows.singleWhere((r) => !before.contains(r['id']));
    expect(isoDateOf(DateTime.parse(added['started_at'] as String)), _iso(0));
    expect(added['meal_slot'], 'breakfast');

    await pumpUntil(tester, () => api.logged.isNotEmpty,
        describe: 'the food to reach the account');
    expect(find.text('Undo'), findsOneWidget,
        reason: 'sent while the offer still stands');
    await pumpUntilStoreWritesSettle(tester);

    await tester.tap(find.text('Undo'));
    await pumpUntil(tester, () => api.deleted.isNotEmpty,
        describe: 'the undone food to be deleted on the account');
    expect(api.deleted, [added['id']]);
    expect(api.foodOf('u1').toSet(), before);
    expect(ids(store), before);
    await tester.pump();
    expect(_foods(tester, 'breakfast'), isEmpty);
    expect(find.text('Oats removed'), findsOneWidget);
    expect(find.text('Restored'), findsNothing);
  }));

  testWidgets('one that is kept is logged once', _diary((tester, store) async {
    final api = usualOats();
    await _openToday(tester, api, store);
    await tester.tap(_usual('breakfast', 'Oats'));
    await pumpUntil(tester, () => tester.any(find.text('Oats added')),
        describe: 'the undo offer');
    await _finish(tester);
    expect(api.logged, ['Oats']);
    expect(api.deleted, isEmpty);
    expect(_foods(tester, 'breakfast'), ['Oats']);
  }));

  testWidgets('a push under way shows no banner and moves no button, and a food '
      'tapped during it is sent too', _diary((tester, store) async {
    final api = usualOats()
      ..serve('u1', 'toast1', 'Toast', daysAgo: 1)
      ..serve('u1', 'toast2', 'Toast', daysAgo: 2);
    await _openToday(tester, api, store);
    final toast = _usual('breakfast', 'Toast');
    final at = tester.getRect(toast);
    final hold = api.heldLog = Completer<void>();
    await tester.tap(_usual('breakfast', 'Oats'));
    await pumpUntil(tester, () => tester.any(find.text('Oats added')),
        describe: 'the undo offer');
    await tester.pump();
    expect(api.logged, isEmpty);
    expect(store.hasPending, isTrue);
    expect(find.text(_unsent), findsNothing);
    expect(tester.getRect(toast), at);

    await tester.tap(toast);
    await pumpUntil(tester, () => tester.any(find.text('Toast added')),
        describe: 'the second undo offer');
    hold.complete();
    await pumpUntil(tester, () => api.logged.length == 2,
        describe: 'both foods to reach the account');
    await pumpUntilStoreWritesSettle(tester);
    await tester.pump();
    expect(api.logged, unorderedEquals(['Oats', 'Toast']));
    expect(store.hasPending, isFalse);
    expect(find.text(_unsent), findsNothing);
  }));

  testWidgets('Undo while the push is under way still deletes it on the account',
      _diary((tester, store) async {
    final api = usualOats();
    await _openToday(tester, api, store);
    final before = ids(store);
    final hold = api.heldLog = Completer<void>();
    await tester.tap(_usual('breakfast', 'Oats'));
    await pumpUntil(tester, () => tester.any(find.text('Oats added')),
        describe: 'the undo offer');
    await pumpUntilStoreWritesSettle(tester);
    await tester.tap(find.text('Undo'));
    await pumpUntil(tester, () => _foods(tester, 'breakfast').isEmpty,
        describe: 'the undone food to go');
    hold.complete();
    await pumpUntil(tester, () => api.deleted.isNotEmpty,
        describe: 'the delete to follow the push');
    expect(api.foodOf('u1').toSet(), before);
    expect(ids(store), before);
  }));

  testWidgets('Undo after the page has gone still deletes it on the account',
      _diary((tester, store) async {
    final api = usualOats();
    await _openToday(tester, api, store);
    final before = ids(store);
    await tester.tap(_usual('breakfast', 'Oats'));
    await pumpUntil(tester, () => api.logged.isNotEmpty,
        describe: 'the food to reach the account');
    await pumpUntil(tester, () => tester.any(find.text('Oats added')),
        describe: 'the undo offer');
    await pumpUntilStoreWritesSettle(tester);
    await tester.pumpWidget(const MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SizedBox(),
    ));
    expect(find.byType(NutritionScreen, skipOffstage: false), findsNothing);
    await tester.tap(find.text('Undo'));
    await pumpUntil(tester, () => api.deleted.isNotEmpty,
        describe: 'the delete to reach the account');
    expect(api.foodOf('u1').toSet(), before);
    expect(ids(store), before);
  }));

  testWidgets('a push that never ends does not keep a refresh from the goal, nor '
      'mark the page offline', _diary((tester, store) async {
    final api = usualOats();
    await _openToday(tester, api, store);
    final hold = api.heldLog = Completer<void>();
    await tester.tap(_usual('breakfast', 'Oats'));
    await pumpUntil(tester, () => tester.any(find.text('Oats added')),
        describe: 'the undo offer');
    await _openDay(tester, 1);
    await tester.pump(const Duration(seconds: 11));
    await pumpUntil(tester, () => tester.any(find.text('2,210 kcal left')),
        describe: "yesterday's goal");
    await _refreshPage(tester, stuckFor: const Duration(seconds: 11));
    expect(api.logged, isEmpty);
    expect(
        tester
            .widget<PendingSyncBanner>(find.byType(PendingSyncBanner))
            .isOnline,
        isTrue);
    expect(find.text('2,210 kcal left'), findsOneWidget);
    hold.complete();
    await pumpUntil(tester, () => api.logged.isNotEmpty,
        describe: 'the held push to end');
  }));

  testWidgets('a push that fails shows the food as unsent',
      _diary((tester, store) async {
    final api = usualOats()..failLog = true;
    await _openToday(tester, api, store);
    expect(find.text(_unsent), findsNothing);
    await tester.tap(_usual('breakfast', 'Oats'));
    await pumpUntil(tester, () => tester.any(find.text(_unsent)),
        describe: 'the banner for the unsent food');
    expect(_foods(tester, 'breakfast'), ['Oats']);
  }));

  testWidgets('consent answered after a change of day logs to the tapped day',
      _diary((tester, store) async {
    final api = usualOats();
    await _openToday(tester, api, store);
    final before = ids(store);
    final hold = api.heldConsent = Completer<void>();
    await tester.tap(_usual('breakfast', 'Oats'));
    await pumpUntil(tester, () => api.consentReads == 1,
        describe: 'consent to be asked about');
    await _openDay(tester, 40);
    expect(ids(store), before);
    hold.complete();
    await pumpUntil(tester, () => store.rows.length > before.length,
        describe: 'the food to be logged');
    final added = store.rows.singleWhere((r) => !before.contains(r['id']));
    expect(isoDateOf(DateTime.parse(added['started_at'] as String)), _iso(0));
    await pumpUntil(tester, () => tester.any(find.text('Oats added')),
        describe: 'the undo offer');
  }));

  testWidgets("a meal's + answered after a change of day adds to the tapped day",
      _diary((tester, store) async {
    final api = usualOats();
    await _openToday(tester, api, store);
    final before = ids(store);
    final hold = api.heldConsent = Completer<void>();
    await tester.tap(find.byTooltip('Add food to Dinner'));
    await pumpUntil(tester, () => api.consentReads == 1,
        describe: 'consent to be asked about');
    await _openDay(tester, 40);
    hold.complete();
    await pumpUntil(tester, () => tester.any(find.byType(NutritionLogSheet)),
        describe: 'the form');
    await _turnPage(tester);
    await tester.tap(find.byTooltip('Add Oats to Dinner'));
    await pumpUntil(tester, () => store.rows.length > before.length,
        describe: 'the food to be logged');
    final added = store.rows.singleWhere((r) => !before.contains(r['id']));
    expect(isoDateOf(DateTime.parse(added['started_at'] as String)), _iso(0));
    expect(added['meal_slot'], 'dinner');
  }));

  for (final (change, next) in const [
    ('another account signs in', 'u2'),
    ('the account signs out and back in', 'u1'),
  ]) {
    testWidgets('nothing is written when $change while consent waits',
        _diary((tester, store) async {
      final api = usualOats();
      await _openToday(tester, api, store);
      final hold = api.heldConsent = Completer<void>();
      await tester.tap(_usual('breakfast', 'Oats'));
      await pumpUntil(tester, () => api.consentReads == 1,
          describe: 'consent to be asked about');
      // As the app signs out: the phone's rows go, then the event arrives.
      unawaited(store.clear());
      await pumpUntilStoreWritesSettle(tester);
      api.switchTo(null);
      await tester.pump();
      api.switchTo(next);
      await pumpUntil(tester, () => tester.any(find.text('2,560 kcal left')),
          describe: "the next session's day");
      hold.complete();
      await _turnPage(tester);
      await pumpUntilStoreWritesSettle(tester);
      expect(find.text('Oats added'), findsNothing);
      expect(_foods(tester, 'breakfast'), isEmpty);
      expect(ids(store).difference({'oats1', 'oats2'}), isEmpty);
      expect(api.logged, isEmpty);
    }));
  }

  testWidgets('a failed read of the usual foods is asked again by a pull',
      _diary((tester, store) async {
    final api = _DiaryApi()
      ..serve('u1', 'oats1', 'Oats', daysAgo: 8)
      ..serve('u1', 'oats2', 'Oats', daysAgo: 9)
      ..failFoodDays.add(_iso(20));
    await tester.pumpWidget(_app(api, store));
    await pumpUntil(tester, () => tester.any(find.text('2,560 kcal left')),
        describe: "today's goal");
    expect(api.failedFoodReads, greaterThan(0));
    expect(_usual('breakfast', 'Oats'), findsNothing);

    api.failFoodDays.clear();
    unawaited(
        tester.widget<HubTabBody>(find.byType(HubTabBody)).onRefresh!());
    await pumpUntil(tester, () => tester.any(_usual('breakfast', 'Oats')),
        describe: 'the usual food once its days are read');
  }));

  testWidgets('an old day reads the 28 days before it for its usual foods',
      _diary((tester, store) async {
    final api = _DiaryApi()
      ..serve('u1', 'oats1', 'Oats', daysAgo: 65)
      ..serve('u1', 'oats2', 'Oats', daysAgo: 66);
    await _openToday(tester, api, store);
    expect(api.foodReads.expand((d) => d), isNot(contains(_iso(66))));
    await _openDay(tester, 40);
    await pumpUntil(tester, () => tester.any(_usual('breakfast', 'Oats')),
        describe: "that day's usual food");
  }));

  testWidgets('on an old day it is logged to that day',
      _diary((tester, store) async {
    for (final daysAgo in [41, 42]) {
      await _eat(tester, store, 'Oats', daysAgo: daysAgo);
    }
    await _openOffline(tester, store);
    expect(_usual('breakfast', 'Oats'), findsNothing,
        reason: 'usual looks back 28 days from the viewed day');
    await _openDay(tester, 40);
    await tester.tap(_usual('breakfast', 'Oats'));
    await pumpUntil(tester, () => _foods(tester, 'breakfast').isNotEmpty,
        describe: 'the food to be logged');
    expect([
      for (final r in store.rows)
        isoDateOf(DateTime.parse(r['started_at'] as String)),
    ], unorderedEquals([_iso(40), _iso(41), _iso(42)]));
  }));

  testWidgets('without health-data consent it asks, and writes nothing',
      _diary((tester, store) async {
    for (final daysAgo in [1, 2]) {
      await _eat(tester, store, 'Oats', daysAgo: daysAgo);
    }
    await tester.pumpWidget(_app(_NoConsentApi(), store));
    await tester.pump();
    final before = ids(store);
    await tester.tap(_usual('breakfast', 'Oats'));
    await _turnPage(tester);
    final l10n = lookupAppLocalizations(const Locale('en'));
    expect(find.text(l10n.healthConsentFoodTitle), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, l10n.commonCancel));
    await _turnPage(tester);
    await pumpUntilStoreWritesSettle(tester);
    expect(find.text('Oats added'), findsNothing);
    expect(ids(store), before);
  }));

  testWidgets('Undo after the account changed deletes nothing',
      _diary((tester, store) async {
    final api = usualOats();
    await _openToday(tester, api, store);
    await tester.tap(_usual('breakfast', 'Oats'));
    await pumpUntil(tester, () => tester.any(find.text('Oats added')),
        describe: 'the undo offer');
    await pumpUntilStoreWritesSettle(tester);
    final before = ids(store);
    expect(before, hasLength(3));

    // The client changes user before its auth event arrives.
    api.uid = 'u2';
    await tester.tap(find.text('Undo'));
    await tester.pump();
    await _finish(tester);
    expect(ids(store), before);
    expect(api.deleted, isEmpty);
  }));
}

void _savedFoodTests() {
  for (final (label, confirm, banner, subdir) in const [
    ('Save as a meal', 'Save meal', 'Meal saved.', 'meal_templates'),
    ('Save as a recipe', 'Save recipe', 'Recipe saved.', 'recipes'),
  ]) {
    // The pre-existing bug the disk check pins (followups, 2026-08-18):
    // `initState` called `loadAll()` instead of `init()`, so both owned stores
    // had a null `dir` and every save died on `dir!`. The row still landed in
    // `rowsById`, so a test asserting the list went green over a save that
    // reached neither disk nor the server.
    testWidgets("$label writes one meal's foods to disk once, offers them in "
        'the add form, and can be picked again', _diary((tester, store) async {
      await _eat(tester, store, 'Oats');
      await _eat(tester, store, 'Coffee', kcal: 5);
      await _eat(tester, store, 'Soup', slot: 'dinner');
      await _openOffline(tester, store);

      await _pickFromMeal(tester, 'Breakfast', label);
      await tester.enterText(find.byType(TextField).first, 'My usual');
      await tester.tap(find.widgetWithText(TextButton, confirm));
      await pumpUntil(tester, () => tester.any(find.text(banner)),
          describe: 'the save to finish');
      await pumpUntilStoreWritesSettle(tester);

      final written = _written(subdir);
      expect(written, hasLength(1),
          reason: 'on disk once, not only in memory');
      expect(written.single, contains('My usual'));
      expect(written.single, contains('Oats'));
      expect(written.single, contains('Coffee'));
      expect(written.single, isNot(contains('Soup')));

      await _finish(tester);
      await _openLogFood(tester);
      expect(find.text(_savedHeading), findsOneWidget);
      expect(find.text('My usual'), findsOneWidget);
      await _closeForm(tester);

      await _pickFromMeal(tester, 'Breakfast', label);
      expect(find.byType(AlertDialog), findsOneWidget);
    }));
  }

  testWidgets('a saved meal and a saved recipe logged on a past day are stamped '
      'with that day', _diary((tester, store) async {
    await tester.runAsync(() async {
      final meals = LocalMealTemplateStore();
      await meals.init();
      await meals.createLocal(mark: meals.accountMark(), name: 'Dinner again', items: [
        StoredMealTemplateItem(itemName: 'Pasta', calories: 600),
        StoredMealTemplateItem(itemName: 'Salad', calories: 80),
      ]);
      final recipes = LocalRecipeStore();
      await recipes.init();
      await recipes.createLocal(mark: recipes.accountMark(), name: 'Big pot', servings: 1, ingredients: [
        StoredRecipeIngredient(itemName: 'Beans', quantity: 1, calories: 300),
      ]);
    });
    await _openOffline(tester, store);
    // The form offers what was loaded when it opened.
    await pumpUntilStoreWritesSettle(tester);
    await _openDay(tester, 1);
    await _addTo(tester, 'Dinner');
    for (final (food, rows) in [('Dinner again', 2), ('Big pot', 3)]) {
      await tester.tap(find.byTooltip('Add $food to Dinner'));
      await pumpUntil(tester, () => store.rows.length == rows,
          describe: '$food to be logged');
      await pumpUntilStoreWritesSettle(tester);
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.tap(find.text('Done'));
    await _turnPage(tester);

    expect(_foods(tester, 'dinner'),
        unorderedEquals(['Pasta', 'Salad', 'Big pot']));
    expect({
      for (final r in store.rows)
        isoDateOf(DateTime.parse(r['started_at'] as String)),
    }, {_iso(1)}, reason: 'a back-filled food must land on the viewed day');
  }));

  testWidgets('recent foods reach the add form', _diary((tester, store) async {
    await _eat(tester, store, 'Oats', daysAgo: 3);
    await _openOffline(tester, store);
    expect(find.text('Oats'), findsNothing);
    await _openLogFood(tester);
    expect(find.text('Eaten recently'), findsOneWidget);
    expect(find.text('Oats'), findsOneWidget);
  }));

  testWidgets('a saved food deleted in the add form is deleted on the account, '
      'though nothing was logged', _diary((tester, store) async {
    final api = _DiaryApi()
      ..savedMeals.add('Race morning')
      ..savedRecipes.add('Big pot');
    await _openToday(tester, api, store);
    await pumpUntil(
        tester,
        () =>
            _written('meal_templates').isNotEmpty &&
            _written('recipes').isNotEmpty,
        describe: "the account's saved foods");
    await pumpUntilStoreWritesSettle(tester);
    await tester.pump();
    await _openLogFood(tester);
    for (final name in ['Race morning', 'Big pot']) {
      await tester.tap(find.byTooltip('Remove $name'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Delete')));
      await tester.pumpAndSettle();
      expect(find.text(name), findsNothing);
      await pumpUntilStoreWritesSettle(tester);
    }
    expect(api.deletedSaved, isEmpty);
    await _closeForm(tester);
    await pumpUntil(tester, () => api.deletedSaved.length == 2,
        describe: 'both deletes to reach the account');
    expect(api.deletedSaved, ['Race morning', 'Big pot']);
    expect(store.rows, isEmpty);
  }));

  testWidgets('with Recently deleted on, a saved meal deleted in the add form '
      'is said to be restorable once the delete is sent',
      _diary((tester, store) async {
    addTearDown(() => recentlyDeletedSwitch.debugSet(null, null));
    recentlyDeletedSwitch.debugSet('u1', true);
    final api = _DiaryApi()
      ..trashOn = true
      ..savedMeals.add('Race morning');
    await _openToday(tester, api, store);
    await pumpUntil(tester, () => _written('meal_templates').isNotEmpty,
        describe: "the account's saved meal");
    await pumpUntilStoreWritesSettle(tester);
    await tester.pump();
    await _openLogFood(tester);
    await tester.tap(find.byTooltip('Remove Race morning'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(find.descendant(of: dialog, matching: find.text('Delete for good')),
        findsOneWidget);
    await tester
        .tap(find.descendant(of: dialog, matching: find.text('Delete')));
    await tester.pumpAndSettle();
    await pumpUntilStoreWritesSettle(tester);
    expect(find.textContaining('You can restore it'), findsNothing);
    await _closeForm(tester);
    await pumpUntil(
        tester,
        () => tester.any(find
            .text('Race morning is deleted. You can restore it for 28 days.')),
        describe: 'the restore to be said');
    expect(api.trashed, hasLength(1));
    expect(api.deletedSaved, isEmpty);
  }));

  for (final (kind, subdir) in const [
    ('meal', 'meal_templates'),
    ('recipe', 'recipes'),
  ]) {
    testWidgets("a saved $kind deleted in Today's form does not come back "
        'before the account hears of it', _diary((tester, store) async {
      final meal = kind == 'meal';
      final api = _DiaryApi();
      (meal ? api.savedMeals : api.savedRecipes).add('Big pot');
      await _openToday(tester, api, store);
      await _refreshPage(tester);
      await pumpUntilStoreWritesSettle(tester);
      expect(_written(subdir), hasLength(1));

      // Today's form keeps stores of its own over the same files.
      api.failDeleteSaved = true;
      await tester.runAsync(() async {
        if (meal) {
          final other = LocalMealTemplateStore();
          await other.init();
          await other.deleteLocal('Big pot');
        } else {
          final other = LocalRecipeStore();
          await other.init();
          await other.deleteLocal('Big pot');
        }
      });
      await _refreshPage(tester);
      await _openLogFood(tester);
      expect(find.byType(NutritionLogSheet), findsOneWidget);
      expect(find.text('Big pot'), findsNothing);
      await _closeForm(tester);
      expect(_written(subdir).single, contains('pending_delete'));
      expect(api.deletedSaved, isEmpty);

      api.failDeleteSaved = false;
      await _refreshPage(tester);
      expect(api.deletedSaved, ['Big pot']);
      expect(_written(subdir), isEmpty);
    }));
  }

  testWidgets('a saved meal and a recipe changed in Waiting for you are the '
      'changed ones here', _diary((tester, store) async {
    final api = _DiaryApi()
      ..savedMeals.add('Oats')
      ..savedRecipes.add('Big pot');
    await _openToday(tester, api, store);
    await _refreshPage(tester);
    await pumpUntilStoreWritesSettle(tester);

    api
      ..savedMeals.replaceRange(0, 1, ['Big oats'])
      ..savedRecipes.replaceRange(0, 1, ['Small pot']);
    await tester.runAsync(() async {
      for (final kind in ['saved_meal', 'recipe']) {
        final answered = ChangeRequest(
            id: kind, itemKind: kind, itemId: 'x', action: 'edit', status: 'applied');
        expect(await ChangedItems(api: api).show(answered), isTrue);
      }
    });
    changeRequestsAnswered.value++;
    await pumpUntilStoreWritesSettle(tester);
    await _openLogFood(tester);
    expect(find.text('Big oats'), findsOneWidget);
    expect(find.text('Small pot'), findsOneWidget);
    expect(find.text('Oats'), findsNothing);
    expect(find.text('Big pot'), findsNothing);
  }));

  testWidgets("one account's saved meals leave with it",
      _diary((tester, store) async {
    await tester.runAsync(() async {
      final saved = LocalMealTemplateStore();
      await saved.init();
      await saved.createLocal(mark: saved.accountMark(), name: 'Race morning', items: const []);
    });
    final api = _DiaryApi()..failFood = true;
    await tester.pumpWidget(_app(api, store));
    await pumpUntil(tester, () => tester.any(find.text(_loadFailed)),
        describe: 'the arrival refresh to end');
    await _openLogFood(tester);
    expect(find.text('Race morning'), findsOneWidget);
    await _closeForm(tester);

    api.switchTo(null);
    await tester.pump();
    await pumpUntil(tester, () => _written('meal_templates').isEmpty,
        describe: 'the saved meal to go');
    api.switchTo('u2');
    await tester.pump();
    await _openLogFood(tester);
    expect(find.byType(NutritionLogSheet), findsOneWidget);
    expect(find.text('Race morning'), findsNothing);
  }));
}

/// A signed-in client whose food-log pull is driven by the test: it never
/// answers while [hold] is set, which is what "the arrival refresh is still in
/// flight" looks like from the screen's side.
class _SlowFoodApi extends ApiClient {
  _SlowFoodApi({this.hold = false});

  final bool hold;
  final Completer<void> gate = Completer<void>();
  int pulls = 0;

  @override
  String? get userId => 'u1';

  @override
  Future<bool> fetchHealthDataConsented() async => true;

  @override
  Future<List<FoodLogRow>> fetchFoodLog({
    required DateTime from,
    required DateTime to,
  }) async {
    pulls++;
    if (hold) await gate.future;
    // Aborting the rest of the refresh chain here keeps the fake to one
    // override: every later hop would need a stub of its own, and the screen
    // already treats a mid-refresh failure as "offline, use the cache".
    throw StateError('offline');
  }

  @override
  Future<List<ActivityRow>> fetchActivitiesBetween({
    required DateTime from,
    required DateTime to,
  }) async =>
      const [];
}

/// A signed-in runner with body metrics on file (a 2560 kcal base goal), a
/// 10 km run [runDaysAgo] days back, and the food [serve] gave the account.
class _DiaryApi extends ApiClient {
  _DiaryApi({this.runDaysAgo = 300});

  int runDaysAgo;

  /// Every span of workouts read.
  final List<List<String>> workoutReads = [];

  /// Reads parked until completed: any that covers the day.
  final Map<String, Completer<void>> heldFood = {};

  /// Only the read of that one day, which the page's own goal waits for; the
  /// picker reads its goals by the week.
  final Map<String, Completer<void>> heldDayWorkouts = {};
  final Set<String> dayWorkoutReads = {};

  /// Any workout read that covers the day fails.
  final Set<String> failActivities = {};
  bool failFood = false;

  /// Any food read that covers the day fails.
  final Set<String> failFoodDays = {};
  bool failProfile = false;
  bool failLog = false;

  /// While set, a push waits here before the account takes the food.
  Completer<void>? heldLog;

  /// While set, the consent answer waits here.
  Completer<void>? heldConsent;
  int consentReads = 0;
  int failedFoodReads = 0;
  int profileReads = 0;
  final List<List<String>> foodReads = [];

  final Map<String, List<FoodLogRow>> _food = {};
  final List<String> logged = [];
  final List<String> deleted = [];
  final List<String> updated = [];

  /// Named foods the account has saved; their name is their id.
  final List<String> savedMeals = [];
  final List<String> savedRecipes = [];
  final List<String> deletedSaved = [];
  bool failDeleteSaved = false;

  /// The signed-in account, changed on the one client as the app does it.
  String? uid = 'u1';
  final _authUsers = StreamController<String?>.broadcast();

  @override
  Stream<String?> get authUserChanges => _authUsers.stream;

  void switchTo(String? user) {
    uid = user;
    _authUsers.add(user);
  }

  void serve(String user, String id, String name, {int daysAgo = 0}) =>
      (_food[user] ??= []).add(_row(user, id, name,
          startedAt: _noon(daysAgo), mealSlot: 'breakfast', calories: 350));

  static FoodLogRow _row(
    String user,
    String id,
    String name, {
    required DateTime startedAt,
    String? mealSlot,
    double? calories,
  }) =>
      FoodLogRow(
        id: id,
        userId: user,
        itemName: name,
        mealSlot: mealSlot,
        calories: calories,
        isPublic: false,
        isEstimate: false,
        loggedByConnector: false,
        startedAt: startedAt,
        createdAt: startedAt,
        lastModifiedAt: DateTime.now().toUtc(),
      );

  static List<String> _days(DateTime from, DateTime to) => [
        for (var d = from;
            d.isBefore(to);
            d = DateTime(d.year, d.month, d.day + 1))
          isoDateOf(d),
      ];

  @override
  String? get userId => uid;

  @override
  Future<bool> fetchHealthDataConsented() async {
    consentReads++;
    await heldConsent?.future;
    return true;
  }

  @override
  Future<List<FoodLogRow>> fetchFoodLog({
    required DateTime from,
    required DateTime to,
  }) async {
    final user = uid;
    final days = _days(from, to);
    foodReads.add(days);
    await Future.wait(
        {for (final day in days) ?heldFood[day]}.map((held) => held.future));
    if (failFood || days.any(failFoodDays.contains)) {
      failedFoodReads++;
      throw StateError('offline');
    }
    return [
      for (final r in _food[user] ?? const <FoodLogRow>[])
        if (!r.startedAt.isBefore(from) && r.startedAt.isBefore(to)) r,
    ];
  }

  @override
  Future<FoodLogRow> logFood({
    String? id,
    required DateTime startedAt,
    required String itemName,
    String? mealSlot,
    double? calories,
    double? proteinG,
    double? carbsG,
    double? fatG,
    double? fiberG,
    double? sugarG,
    double? sodiumMg,
    double? saturatedFatG,
    double? cholesterolMg,
    bool isEstimate = false,
    bool isPublic = false,
    String? productRef,
    DateTime? lastModifiedAt,
  }) async {
    final user = uid!;
    await heldLog?.future;
    if (failLog) throw StateError('refused');
    final row = _row(user, id!, itemName,
        startedAt: startedAt, mealSlot: mealSlot, calories: calories);
    (_food[user] ??= []).add(row);
    logged.add(itemName);
    return row;
  }

  /// Whether Recently deleted is on for this account.
  bool trashOn = false;
  final List<String> trashed = [];
  final List<String> erased = [];

  @override
  Future<bool?> recentlyDeletedOn() async => trashOn;

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async {
    if (!trashOn) return TrashMove.off;
    for (final rows in _food.values) {
      rows.removeWhere((r) => r.id == id);
    }
    trashed.add(id);
    return TrashMove.moved;
  }

  @override
  Future<void> deleteFromTrash(String kind, String id) async => erased.add(id);

  @override
  Future<void> deleteFoodLog(String id) async {
    for (final rows in _food.values) {
      rows.removeWhere((r) => r.id == id);
    }
    deleted.add(id);
  }

  List<String> foodOf(String user) =>
      [for (final r in _food[user] ?? const <FoodLogRow>[]) r.id];

  @override
  Future<void> updateFoodLog(
    String id, {
    String? itemName,
    String? mealSlot,
    double? calories,
    bool clearCalories = false,
    double? proteinG,
    bool clearProteinG = false,
    double? carbsG,
    bool clearCarbsG = false,
    double? fatG,
    bool clearFatG = false,
    double? fiberG,
    double? sugarG,
    double? sodiumMg,
    double? saturatedFatG,
    double? cholesterolMg,
    bool? isPublic,
    DateTime? lastModifiedAt,
  }) async {
    updated.add(id);
  }

  @override
  Future<double?> fetchLatestBodyWeightKg() async => 70;

  @override
  Future<UserProfileRow?> fetchMyProfile() async {
    profileReads++;
    if (failProfile) throw StateError('offline');
    return UserProfileRow(
      id: 'u1',
      profilePrivate: false,
      shadowHidden: false,
      heightCm: 175,
      gender: 'male',
      dateOfBirth: DateTime.utc(DateTime.now().toUtc().year - 30, 1, 1),
      healthDataConsentAt: DateTime.utc(2026, 1, 1),
    );
  }

  @override
  Future<int?> fetchWaterIntake(String isoDay) async => 0;

  @override
  Future<List<ActivityRow>> fetchActivitiesBetween({
    required DateTime from,
    required DateTime to,
  }) async {
    final days = _days(from, to);
    workoutReads.add(days);
    if (days.length == 1) {
      dayWorkoutReads.add(days.single);
      await heldDayWorkouts[days.single]?.future;
    }
    if (days.any(failActivities.contains)) {
      throw StateError('timeline read failed');
    }
    final at = _noon(runDaysAgo);
    return [
      if (!at.isBefore(from) && at.isBefore(to))
        ActivityRow(
          id: 'r1',
          kind: ActivityRow.kindRun,
          startedAt: at,
          summary: const {'distance_m': 10000},
        ),
    ];
  }

  static final _savedAt = DateTime.utc(2026, 1, 1);

  MealTemplateRow _template(String name) => MealTemplateRow(
        id: name,
        userId: 'u1',
        name: name,
        itemCount: 1,
        lastModifiedAt: _savedAt,
        createdAt: _savedAt,
      );

  RecipeRow _recipe(String name) => RecipeRow(
        id: name,
        userId: 'u1',
        name: name,
        servings: 1,
        ingredientCount: 1,
        lastModifiedAt: _savedAt,
        createdAt: _savedAt,
      );

  @override
  Future<List<({MealTemplateRow template, List<MealTemplateItemRow> items})>>
      fetchAllMealTemplates() async => [
            for (final name in savedMeals)
              (
                template: _template(name),
                items: [
                  MealTemplateItemRow(
                      id: '$name-1',
                      templateId: name,
                      position: 0,
                      itemName: 'Bagel',
                      calories: 300),
                ],
              ),
          ];

  @override
  Future<void> deleteMealTemplate(String id) async =>
      _deleteSaved(savedMeals, id);

  void _deleteSaved(List<String> saved, String id) {
    if (failDeleteSaved) throw StateError('offline');
    saved.remove(id);
    deletedSaved.add(id);
  }

  @override
  Future<List<({RecipeRow recipe, List<RecipeIngredientRow> ingredients})>>
      fetchAllRecipes() async => [
            for (final name in savedRecipes)
              (
                recipe: _recipe(name),
                ingredients: [
                  RecipeIngredientRow(
                      id: '$name-1',
                      recipeId: name,
                      position: 0,
                      itemName: 'Beans',
                      quantity: 1,
                      calories: 300),
                ],
              ),
          ];

  @override
  Future<void> deleteRecipe(String id) async => _deleteSaved(savedRecipes, id);
}

/// A signed-in runner who has given no body metrics.
class _NoMetricsApi extends ApiClient {
  @override
  String? get userId => 'u1';

  @override
  Future<bool> fetchHealthDataConsented() async => true;

  @override
  Future<List<FoodLogRow>> fetchFoodLog({
    required DateTime from,
    required DateTime to,
  }) async =>
      const [];

  @override
  Future<double?> fetchLatestBodyWeightKg() async => null;

  @override
  Future<UserProfileRow?> fetchMyProfile() async => null;
}

/// A runner without health-data consent (decisions § 2514).
class _NoConsentApi extends ApiClient {
  @override
  String? get userId => null;

  @override
  Future<bool> fetchHealthDataConsented() async => false;
}

/// A signed-in runner whose water lives on the account (decisions § 3121).
class _WaterApi extends _SlowFoodApi {
  _WaterApi({this.serverMl, this.uid = 'u1'});

  final String uid;
  int? serverMl;
  bool failRead = false;

  /// Thrown instead of an answer, before the change is counted.
  Object? adjustError;

  /// Counts the change, then loses the reply.
  bool loseReply = false;

  /// What another device adds while a tap is out.
  int elsewhere = 0;
  final List<List<Object>> adjusts = [];
  final List<String> ids = [];
  final Set<String> _counted = {};
  final List<Map<String, int>> imports = [];

  @override
  String? get userId => uid;

  void goOffline() {
    failRead = true;
    adjustError = StateError('offline');
  }

  @override
  Future<int?> fetchWaterIntake(String isoDay) async {
    if (failRead) throw StateError('offline');
    return serverMl;
  }

  @override
  Future<int> adjustWaterIntake(
      String isoDay, int deltaMl, String requestId) async {
    adjusts.add([isoDay, deltaMl]);
    ids.add(requestId);
    final error = adjustError;
    if (error != null) throw error;
    if (_counted.add(requestId)) {
      serverMl = (serverMl ?? 0) + deltaMl + elsewhere;
    }
    if (loseReply) throw TimeoutException('no reply');
    return serverMl!;
  }

  @override
  Future<int> importDeviceWater(Map<String, int> days) async {
    imports.add(days);
    return days.length;
  }
}

void _serverWaterTests() {
  final waiting = find.byKey(const Key('nutritionWaterWaiting'));
  final failed = find.byKey(const Key('nutritionWaterLoadFailed'));
  const banner = "Couldn't save your water. Try again.";

  Future<void> showsWater(WidgetTester tester, String litres) => pumpUntil(
      tester, () => tester.any(find.text('$litres / 2 L')),
      describe: 'the water count to be $litres L');

  void expectNoCount() {
    expect(find.text('Water'), findsOneWidget);
    expect(find.textContaining(' / 2 L'), findsNothing);
  }

  void resume(WidgetTester tester) {
    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  testWidgets('the day\'s water is read from the account',
      _diary((tester, store) async {
    await tester.pumpWidget(_app(_WaterApi(serverMl: 750), store));
    await showsWater(tester, '0.75');
  }));

  testWidgets(
      'a tap sends a change, not a total, and shows the account\'s '
      'answer', _diary((tester, store) async {
    final api = _WaterApi(serverMl: 500)..elsewhere = 250;
    await tester.pumpWidget(_app(api, store));
    await showsWater(tester, '0.5');
    await tester.tap(find.byTooltip('Add water'));
    // The fake answers 250 ml more than the tap added, as another device
    // would: the screen shows the account's total, not its own guess.
    await showsWater(tester, '1');
    expect(api.adjusts, [
      [isoDateOf(DateTime.now()), 250]
    ]);
  }));

  testWidgets(
      'water added elsewhere shows on coming back to the app, and on a '
      'pull down', _diary((tester, store) async {
    final api = _WaterApi(serverMl: 500);
    await tester.pumpWidget(_app(api, store));
    await showsWater(tester, '0.5');
    // The day's food has loaded too, so only the water has to be read again.
    await tester.pump(const Duration(seconds: 1));

    api.serverMl = 1000;
    resume(tester);
    await showsWater(tester, '1');

    api.serverMl = 1500;
    final refresh = tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator).first)
        .onRefresh();
    await showsWater(tester, '1.5');
    await refresh;
    expect(api.adjusts, isEmpty);
  }));

  testWidgets('a refused tap puts the count back and says so',
      _diary((tester, store) async {
    final api = _WaterApi(serverMl: 500)
      ..adjustError =
          const PostgrestException(message: 'day out of range', code: '22023');
    await tester.pumpWidget(_app(api, store));
    await showsWater(tester, '0.5');
    await tester.tap(find.byTooltip('Add water'));
    await pumpUntil(tester, () => tester.any(find.text(banner)),
        describe: 'the failure banner');
    expect(find.text('0.5 / 2 L'), findsOneWidget);
  }));

  testWidgets(
      'a count that cannot be read says so instead of 0, and Retry '
      'reads it', _diary((tester, store) async {
    final api = _WaterApi(serverMl: 500)..failRead = true;
    await tester.pumpWidget(_app(api, store));
    await pumpUntil(tester, () => tester.any(failed),
        describe: 'the failed read to show');
    expectNoCount();
    expect(find.text("Couldn't load your water for this day."), findsOneWidget);
    expect(_enabled(tester, 'Remove water'), isFalse);
    api.failRead = false;
    await tester.tap(find.descendant(of: failed, matching: find.text('Retry')));
    await showsWater(tester, '0.5');
    expect(_enabled(tester, 'Remove water'), isTrue);
  }));

  testWidgets(
      'a tap made offline survives a restart with no signal and is '
      'sent once on resume', _diary((tester, store) async {
    final before = _WaterApi(serverMl: 500);
    await tester.pumpWidget(_app(before, store));
    await showsWater(tester, '0.5');
    before.goOffline();
    await tester.tap(find.byTooltip('Add water'));
    await pumpUntil(tester, () => tester.any(waiting),
        describe: 'the tap to be kept');
    expect(find.text('0.75 / 2 L'), findsOneWidget);
    expect(find.text(banner), findsNothing);

    // A new client is a new process: only the phone's storage carries over.
    await tester.pumpWidget(const SizedBox());
    final api = _WaterApi(serverMl: 500)..goOffline();
    await tester.pumpWidget(_app(api, store));
    await showsWater(tester, '0.75');
    expect(waiting, findsOneWidget);

    api
      ..failRead = false
      ..adjustError = null;
    resume(tester);
    await pumpUntil(tester, () => !tester.any(waiting),
        describe: 'the tap to be sent');
    expect(find.text('0.75 / 2 L'), findsOneWidget);
    expect(api.serverMl, 750);
    final sent = api.ids.length;
    resume(tester);
    await tester.pump();
    await tester.pump();
    expect(api.ids.length, sent, reason: 'nothing is left to send');
    expect({...before.ids, ...api.ids}, hasLength(1));
  }));

  testWidgets('a tap whose reply was lost is sent again with the same id',
      _diary((tester, store) async {
    final api = _WaterApi(serverMl: 500);
    await tester.pumpWidget(_app(api, store));
    await showsWater(tester, '0.5');
    api.loseReply = true;
    await tester.tap(find.byTooltip('Add water'));
    await pumpUntil(tester, () => tester.any(waiting),
        describe: 'the tap to be kept');
    api.loseReply = false;
    resume(tester);
    await pumpUntil(tester, () => !tester.any(waiting),
        describe: 'the tap to be sent again');
    expect(find.text('0.75 / 2 L'), findsOneWidget);
    expect(api.ids, hasLength(2));
    expect(api.ids.toSet(), hasLength(1));
    expect(api.serverMl, 750);
  }));

  testWidgets('another account sees and sends none of the waiting taps',
      _diary((tester, store) async {
    final first = _WaterApi(serverMl: 500);
    await tester.pumpWidget(_app(first, store));
    await showsWater(tester, '0.5');
    first.goOffline();
    await tester.tap(find.byTooltip('Add water'));
    await pumpUntil(tester, () => tester.any(waiting),
        describe: 'the tap to be kept');

    await tester.pumpWidget(const SizedBox());
    final second = _WaterApi(uid: 'u2')..goOffline();
    await tester.pumpWidget(_app(second, store));
    await pumpUntil(tester, () => tester.any(failed),
        describe: 'the second account\'s unknown count');
    expect(waiting, findsNothing);
    expectNoCount();
    expect(second.ids, isEmpty);
  }));

  testWidgets('a tap on a day never read is kept and counted once it can be',
      _diary((tester, store) async {
    final api = _WaterApi(serverMl: 500)..goOffline();
    await tester.pumpWidget(_app(api, store));
    await pumpUntil(tester, () => tester.any(failed),
        describe: 'the failed read to show');
    await tester.tap(find.byTooltip('Add water'));
    await pumpUntil(tester, () => tester.any(waiting),
        describe: 'the tap to be kept');
    expectNoCount();
    api
      ..failRead = false
      ..adjustError = null;
    resume(tester);
    await showsWater(tester, '0.75');
    expect(failed, findsNothing);
  }));

  testWidgets('a read that fails just after the move keeps the moved count',
      _diary((tester, store) async {
    SharedPreferences.setMockInitialValues({
      'water_ml_u1_${waterDayKey(isoDateOf(DateTime.now()))}': 750,
    });
    final api = _WaterApi()..failRead = true;
    await tester.pumpWidget(_app(api, store));
    await showsWater(tester, '0.75');
    expect(api.imports, hasLength(1));
  }));

  testWidgets('signed out, a tap right after a step counts for that day only',
      _diary((tester, store) async {
    SharedPreferences.setMockInitialValues({
      'water_ml_anon_${waterDayKey(isoDateOf(DateTime.now()))}': 1000,
    });
    await tester.pumpWidget(_app(_NoConsentApi(), store));
    await showsWater(tester, '1');
    await _openDay(tester, 1);
    await tester.tap(find.byTooltip('Add water'));
    await showsWater(tester, '0.25');
    await tester.tap(find.text('Today'));
    await showsWater(tester, '1');
  }));

  testWidgets(
      'this phone\'s own counts move to the account, an earlier move '
      'or not', _diary((tester, store) async {
    SharedPreferences.setMockInitialValues({
      'water_moved_u1': true,
      'water_ml_u1_2026-8-3': 750,
      'water_ml_u1_2026-12-1': 0,
      'water_ml_u1_nonsense': 500,
      'water_ml_u2_2026-8-3': 1000,
    });
    final api = _WaterApi(serverMl: 0);
    await tester.pumpWidget(_app(api, store));
    await pumpUntil(tester, () => api.imports.isNotEmpty,
        describe: 'the move to run');
    await tester.runAsync(() async {
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().where((k) => k.startsWith('water_ml_u1_')),
          isEmpty);
      expect(prefs.getInt('water_ml_u2_2026-8-3'), 1000,
          reason: 'another account\'s count is not this runner\'s');
    });
    expect(api.imports, [
      {'2026-08-03': 750}
    ]);

    await _openDay(tester, 1);
    await tester.pump();
    await tester.pump();
    expect(api.imports.length, 1, reason: 'nothing is left to move');
  }));
}

void _livenessTests() {
  testWidgets('the viewed day survives a switch away from the tab',
      _diary((tester, store) async {
    // NutritionScreen is a tab body of the fitness hub's TabBarView, which
    // disposes the tabs either side of the visible one. Without
    // AutomaticKeepAliveClientMixin the day the user stepped to — and the
    // whole arrival refresh — was thrown away on every return (issue #921).
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: DefaultTabController(
        length: 2,
        child: Scaffold(
          body: Column(
            children: [
              const TabBar(tabs: [Tab(text: 'Food'), Tab(text: 'Other')]),
              Expanded(
                child: TabBarView(children: [
                  NutritionScreen(api: _OfflineFakeApi(), store: store),
                  const Center(child: Text('other tab')),
                ]),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.pump();
    await _openDay(tester, 1);

    await tester.tap(find.text('Other'));
    await tester.pumpAndSettle();
    expect(find.text('other tab'), findsOneWidget);

    await tester.tap(find.text('Food'));
    await tester.pumpAndSettle();
    expect(_picker(tester).selected, _iso(1),
        reason: 'the tab kept its state instead of re-mounting on today');
    expect(find.text(_hint), findsOneWidget);
  }));

  testWidgets('a day that fails behind another tab is not said there',
      _diary((tester, store) async {
    final api = _DiaryApi();
    final hold = api.heldFood[_iso(0)] = Completer<void>();
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: DefaultTabController(
        length: 2,
        child: Scaffold(
          appBar: AppBar(
            bottom: const TabBar(tabs: [Tab(text: 'Food'), Tab(text: 'Other')]),
          ),
          body: TabBarView(children: [
            NutritionScreen(api: api, store: store),
            const Center(child: Text('other tab')),
          ]),
        ),
      ),
    ));
    await tester.pump();
    await tester.tap(find.text('Other'));
    await tester.pumpAndSettle();
    api.failFood = true;
    hold.complete();
    await pumpUntil(tester, () => api.failedFoodReads > 0,
        describe: 'the read to fail');
    await tester.pump();
    expect(tester.takeAnnouncements().map((a) => a.message),
        isNot(contains(_loadFailed)));
    await tester.tap(find.text('Food'));
    await tester.pumpAndSettle();
    expect(find.text(_loadFailed), findsOneWidget);
  }));

  testWidgets('the day is re-derived at local midnight, not frozen at mount',
      _diary((tester, store) async {
    // The screen is never torn down, so a day stored at mount held for the
    // life of the process and a log filed the next morning landed in
    // yesterday. The roll re-reads the clock and re-pulls the window.
    final api = _DiaryApi();
    await _openToday(tester, api, store);
    int readsOfToday() =>
        api.foodReads.where((days) => days.contains(_iso(0))).length;
    expect(readsOfToday(), 1, reason: 'the arrival refresh');

    final toMidnight =
        Duration(milliseconds: msUntilNextLocalMidnight(DateTime.now()));
    await tester.pump(toMidnight + const Duration(seconds: 1));
    await tester.pump();
    expect(readsOfToday(), 2,
        reason: 'midnight re-pulls the day rather than keeping yesterday');
  }));

  testWidgets('Log food without health-data consent asks first and logs nothing',
      _diary((tester, store) async {
    await tester.pumpWidget(_app(_NoConsentApi(), store));
    await tester.pump();
    final l10n = lookupAppLocalizations(const Locale('en'));
    for (final open in [
      () => _openLogFood(tester),
      () => tester.tap(find.byTooltip('Add food to Lunch')),
    ]) {
      await open();
      await _turnPage(tester);
      expect(find.text(l10n.healthConsentFoodTitle), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, l10n.commonCancel));
      await _turnPage(tester);
      expect(find.byType(NutritionLogSheet), findsNothing);
      expect(store.rows, isEmpty);
    }
  }));

  testWidgets('Log food stays live while the arrival refresh is in flight',
      _diary((tester, store) async {
    // Every way in writes through the offline-first store, so gating them on
    // a server read made the surface's only way in unavailable for the length
    // of a seven-hop refresh (issue #921).
    final api = _SlowFoodApi(hold: true);
    await tester.pumpWidget(_app(api, store));
    await tester.pump();
    expect(api.pulls, greaterThan(0));
    expect(find.text(_loading), findsWidgets,
        reason: 'the refresh is still hanging');

    await _openLogFood(tester);
    expect(find.byType(NutritionLogSheet), findsOneWidget);
    await _closeForm(tester);
    await _addTo(tester, 'Lunch');
    api.gate.complete();
  }));

  testWidgets('the week starts on the day the settings say, also when they load '
      'after the page', _diary((tester, store) async {
    final prefs = Preferences();
    await prefs.init();
    final sync = _Sync(prefs);
    registerActiveSettingsSync(sync);
    addTearDown(() => registerActiveSettingsSync(null));
    await tester
        .pumpWidget(_app(_OfflineFakeApi(), store, settingsSync: sync));
    await tester.pump();
    expect(_picker(tester).weekStartDay, 'monday');

    sync.load({'week_start_day': 'sunday'});
    await tester.pump();
    expect(_picker(tester).weekStartDay, 'sunday');

    await tester.pumpWidget(const SizedBox());
    await tester
        .pumpWidget(_app(_OfflineFakeApi(), store, settingsSync: sync));
    expect(_picker(tester).weekStartDay, 'sunday');
  }));

  testWidgets('open macros are remembered for the account that opened them',
      _diary((tester, store) async {
    final api = _DiaryApi();
    await _openToday(tester, api, store);
    expect(find.text('Targets'), findsNothing);
    await _openMacros(tester);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app(api, store));
    await pumpUntil(tester, () => tester.any(find.text('Targets')),
        describe: 'the macros to open again');

    api.switchTo('u2');
    await pumpUntil(tester, () => tester.any(find.text('2,560 kcal left')),
        describe: "the other account's day");
    expect(find.text('Targets'), findsNothing);

    api.switchTo('u1');
    await pumpUntil(tester, () => tester.any(find.text('Targets')),
        describe: "the first account's macros");
  }));
}
