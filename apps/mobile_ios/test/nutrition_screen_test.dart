import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show FoodLogRow, UserProfileRow;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart'
    show AppTheme, EmptyState, ListCard, ListSkeleton, StatusPill;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/diary_day.dart';
import '../lib/local_food_store.dart';
import '../lib/local_meal_template_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/nutrition_screen.dart';
import '../lib/screens/settings_body_metrics_screen.dart';
import '../lib/widgets/nutrition_log_sheet.dart';
import '../lib/widgets/undo_bar.dart';
import 'app_font.dart';
import 'pump_until.dart';
import 'store_write_watch.dart';
import 'worst_case_layout.dart';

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
  Future<void> deleteLocal(String id) async {
    throw StateError('disk full');
  }
}

Future<({LocalFoodStore store, Directory dir})> _store(String tag) async {
  final dir = Directory.systemTemp.createTempSync('nutrition_screen_$tag');
  final store = LocalFoodStore();
  await store.init(overrideDirectory: dir);
  return (store: store, dir: dir);
}

/// Real file I/O driven from a tap has no completion hook to await, so poll
/// the observable end-state rather than sleeping a fixed duration — a fixed
/// wait races a loaded CI runner, which then tears the temp dir down while
/// the write is still in flight (CI run 29517668370).
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  required String describe,
  Duration timeout = const Duration(seconds: 10),
}) =>
    pumpUntil(tester, done, describe: describe, timeout: timeout);

/// Whether the `OfflineSyncStore` at `<appDocs>/[subdir]` holds an entry yet.
///
/// The wait these two tests need is for a real file write to land, and the
/// predicate that named it used `find.text(<the name>)` — which matches the
/// naming dialog's own `EditableText`, so it was already true at the moment it
/// was asked and spent zero loop turns (decisions § 990). The store's own
/// entry file is observable without the dialog's route pop completing, which a
/// clock-less `pump` cannot drive anyway.
bool _storedUnder(Directory appDocs, String subdir) {
  final dir = Directory('${appDocs.path}/$subdir');
  if (!dir.existsSync()) return false;
  return dir.listSync().whereType<File>().any(
      (f) => f.path.endsWith('.json') && !f.path.endsWith('index.json'));
}

/// Close the armed undo window so the deferred commit runs. The delete tap
/// itself must NOT be wrapped in `runAsync` any more — deferring means no store
/// I/O happens at tap time, and a timer armed in the real zone could not be
/// advanced by `pump` at all.
Future<void> _closeUndoWindow(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 9));

/// Scroll the day list down to the per-entry Delete action before tapping it.
/// The rings card carries the always-available Targets peer entry since
/// decisions § 695, which pushes a single-entry day's delete affordance just
/// past the bottom of the 800x600 test viewport.
Future<void> _tapDelete(WidgetTester tester) async {
  await tester.scrollUntilVisible(find.byTooltip('Delete'), 200,
      scrollable: primaryScrollable());
  await tester.pump();
  await tester.tap(find.byTooltip('Delete'));
}

Widget _app(LocalFoodStore store,
        {double textScale = 1.0, Locale? locale, ThemeData? theme}) =>
    MaterialApp(
      theme: theme,
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: NutritionScreen(api: _OfflineFakeApi(), store: store),
    );

Widget _signedIn(ApiClient api, LocalFoodStore store) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: NutritionScreen(api: api, store: store),
    );

/// Opens the page's ⋮ and picks [label].
Future<void> _pickFromMenu(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('hub-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pump();
}

Future<void> _openLogFood(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('hub-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('nutritionMenuLogFood')));
  await tester.pumpAndSettle();
}

void main() {
  // Pushed on its own, the tab says its title above its controls, which takes
  // the default 800 x 600 surface's last rows below the fold. These tests read
  // the diary's rows, so they lay it out on a taller phone; the worst-case runs
  // below set their own size.
  setUp(() {
    final view = TestWidgetsFlutterBinding.instance.platformDispatcher.implicitView!;
    view.physicalSize = const Size(800, 1000) * view.devicePixelRatio;
  });
  tearDown(() => TestWidgetsFlutterBinding.instance.platformDispatcher
      .implicitView!
      .resetPhysicalSize());
  group('macro ring rendering', _ringRenderingTests);
  group('diary day navigation', _diaryDayTests);
  group('a keep-alive tab that tracks reality', _livenessTests);
  group('water kept on the account', _serverWaterTests);

  setUpAll(() => initializeDateFormatting());
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(debugResetUndo);

  // Issue #1374 TO-6 / TO-10: the day with a meal and water logged, walked at
  // the worst case in every locale. The water row's label, amount and
  // remaining pill shared one Row, and overflowed from 1.5x on 320 dp.
  worstCaseTestWidgets('Nutrition', (tester, locale) async {
    final f = await _store('worstcase_');
    addTearDown(() => f.dir.deleteSync(recursive: true));
    await tester.runAsync(() async {
      await f.store.createLocal(
        startedAt: DateTime.now(),
        itemName: 'Porridge with banana and honey',
        mealSlot: 'breakfast',
        calories: 2450,
      );
    });
    await tester.pumpWidget(
        _app(f.store, textScale: kWorstCaseTextScale, locale: locale));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await walkScrollable(tester, primaryScrollable(), 'Nutrition');
  });

  worstCaseTestWidgets('Nutrition without its workouts',
      (tester, locale) async {
    final f = await _store('worstcase_workouts_');
    addTearDown(() => f.dir.deleteSync(recursive: true));
    final api = _DiaryApi(runDaysAgo: 0)
      ..failActivities.add(_DiaryApi.isoAgo(0));
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: NutritionScreen(api: api, store: f.store),
    ));
    final message =
        lookupAppLocalizations(locale).nutritionWorkoutsLoadFailed;
    await _pumpUntil(tester, () => tester.any(find.text(message)),
        describe: 'the workouts notice');
    await walkScrollable(
        tester, primaryScrollable(), 'Nutrition without its workouts');
    await pumpUntilStoreWritesSettle(tester);
  });

  // Issue #1594 TO-10: does the water row overflow at the largest text size?
  // The real diary at 2x text, before any water, after two glasses, and
  // with the goal passed (the longest amount, the goal pill and three rows
  // of pips between the two buttons).
  //
  // Twice: in the test font, whose glyphs are a full em wide, where the
  // one-line goal pill is allowed its ellipsis; and in the app's own font
  // and theme, where nothing in the header may be cut, the pill included.
  for (final phone in const [Size(360, 800), kWorstCasePhone]) {
    final width = phone.width.toInt();
    for (final (locale, appFont) in [
      for (final appFont in const [false, true])
        for (final locale in kWorstCaseLocales) (locale, appFont),
    ]) {
      testWidgets(
          'the water row and its buttons fit at 2x on $width dp '
          '${appFont ? 'in the app font ' : ''}'
          '[${locale.toLanguageTag()}]', (tester) async {
        if (appFont) await tester.runAsync(loadAppFont);
        useWorstCasePhone(tester);
        tester.view.physicalSize = phone;
        final l10n = l10nFor(locale);
        final f = await _store('water_fit_');
        addTearDown(() => f.dir.deleteSync(recursive: true));
        final header = find.byKey(const Key('nutritionWaterHeader'));
        final add = find.ancestor(
            of: find.byTooltip(l10n.nutritionWaterAdd),
            matching: find.byType(IconButton));
        final remove = find.ancestor(
            of: find.byTooltip(l10n.nutritionWaterRemove),
            matching: find.byType(IconButton));

        // In the tree is not on screen: the list builds a card below the
        // fold. Dragged there from the page's left edge: the heading scrolls
        // with the list, so a jump on the list alone is undone on the next
        // frame.
        Future<void> bringOnScreen() async {
          await tester.pump();
          for (var i = 0; i < 80; i++) {
            if (tester.any(add.hitTestable()) &&
                tester.any(remove.hitTestable())) {
              return;
            }
            await tester.dragFrom(
                Offset(8, phone.height / 2), const Offset(0, -60));
            await tester.pump();
          }
          fail('the water buttons never came on screen');
        }

        Future<void> expectFits(String where) async {
          await bringOnScreen();
          expectNoOverflow(tester, where);
          final card = tester.getRect(
              find.ancestor(of: header, matching: find.byType(ListCard)).first);
          expect(card.left, greaterThanOrEqualTo(0), reason: where);
          expect(card.right, lessThanOrEqualTo(phone.width), reason: where);
          final head = tester.getRect(header);
          expect(head.left, greaterThanOrEqualTo(card.left), reason: where);
          expect(head.right, lessThanOrEqualTo(card.right), reason: where);
          for (final e in find
              .descendant(of: header, matching: find.byType(RichText))
              .evaluate()) {
            final r = tester.getRect(find.byWidget(e.widget));
            expect(r.width, greaterThan(0), reason: where);
            expect(r.left, greaterThanOrEqualTo(head.left - 0.5),
                reason: '$where: ${(e.widget as RichText).text.toPlainText()}');
            expect(r.right, lessThanOrEqualTo(head.right + 0.5),
                reason: '$where: ${(e.widget as RichText).text.toPlainText()}');
            if (find
                    .ancestor(
                        of: find.byWidget(e.widget),
                        matching: find.byType(StatusPill))
                    .evaluate()
                    .isNotEmpty &&
                !appFont) {
              continue;
            }
            expect(
                (e.renderObject! as RenderParagraph).didExceedMaxLines, isFalse,
                reason: '$where cuts '
                    '${(e.widget as RichText).text.toPlainText()}');
          }
          for (final (name, button) in [('add', add), ('remove', remove)]) {
            final r = tester.getRect(button);
            final row = tester.getRect(
                find.ancestor(of: button, matching: find.byType(ListCard)).first);
            expect(r.width, greaterThanOrEqualTo(48), reason: '$where: $name');
            expect(r.height, greaterThanOrEqualTo(48), reason: '$where: $name');
            expect(r.left, greaterThanOrEqualTo(row.left),
                reason: '$where: $name');
            expect(r.right, lessThanOrEqualTo(row.right),
                reason: '$where: $name');
            expect(button.hitTestable(), findsOneWidget,
                reason: '$where: $name is covered or pushed out');
          }
          expect(tester.getRect(remove).right,
              lessThanOrEqualTo(tester.getRect(add).left),
              reason: '$where: the buttons overlap');
        }

        await tester.pumpWidget(_app(f.store,
            textScale: kWorstCaseTextScale,
            locale: locale,
            theme: appFont ? AppTheme.light : null));
        await tester.pump();
        // The arrival refresh ends by drawing the offline notice, which
        // rebuilds the list at its top.
        await _pumpUntil(
            tester, () => tester.any(find.text(l10n.nutritionOfflineCached)),
            describe: 'the arrival refresh to finish');
        await expectFits('no water');

        for (var glass = 1; glass <= 2; glass++) {
          await bringOnScreen();
          await tester.tap(add);
          await _pumpUntil(
              tester, () => tester.any(find.text('$glass × 250 ml')),
              describe: 'the water count to reach $glass');
        }
        await expectFits('two glasses');

        for (var glass = 3; glass <= 24; glass++) {
          await bringOnScreen();
          await tester.tap(add);
          await _pumpUntil(
              tester, () => tester.any(find.text('$glass × 250 ml')),
              describe: 'the water count to reach $glass');
        }
        expect(find.text(l10n.nutritionWaterGoalReached), findsOneWidget);
        await expectFits('the goal passed');

        await bringOnScreen();
        await tester.tap(remove);
        await _pumpUntil(tester, () => tester.any(find.text('23 × 250 ml')),
            describe: 'the remove button to take a glass off');
      });
    }
  }

  testWidgets('renders the empty state when nothing is logged today',
      (tester) async {
    final f = await _store('empty_');
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      expect(find.text('No food logged today'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byType(EmptyState), matching: find.text('Log food')),
          findsOneWidget);
      // Rings + water cards still render with zeros.
      expect(find.text('Water'), findsOneWidget);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('the photo action opens the plate-photo logger when the deploy offers it',
      (tester) async {
    final f = await _store('plate_on_');
    try {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NutritionScreen(
          api: _DiaryApi(runDaysAgo: 30),
          store: f.store,
          loadPlatePhotoAvailable: () async => true,
        ),
      ));
      await tester.pump();
      await tester.pump();
      await _pickFromMenu(tester, 'Log from a photo');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('Take or choose a photo of your meal'),
          findsOneWidget);
      expect(find.byKey(const ValueKey('plate-photo-camera')), findsOneWidget);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('an earlier yes does not open the logger when the account cannot '
      'be asked', (tester) async {
    final f = await _store('plate_unasked_');
    try {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NutritionScreen(
          api: _DiaryApi(runDaysAgo: 30)..failProfile = true,
          store: f.store,
          loadPlatePhotoAvailable: () async => true,
        ),
      ));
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
      await tester.pump(const Duration(seconds: 5));
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('no photo action when the deploy does not offer the logger',
      (tester) async {
    final f = await _store('plate_off_');
    try {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NutritionScreen(
          api: _OfflineFakeApi(),
          store: f.store,
          loadPlatePhotoAvailable: () async => false,
        ),
      ));
      await tester.pump();
      await tester.pump();
      await tester.tap(find.byKey(const Key('hub-menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('nutritionMenuLogFood')), findsOneWidget);
      expect(find.byType(PopupMenuItem<int>), findsOneWidget);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a signed-in runner is not asked for body metrics until a read '
      'says there are none', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    registerActivePreferences(prefs);
    final l10n = lookupAppLocalizations(const Locale('en'));
    final f = await _store('unknown_');
    Widget page(ApiClient api) => MaterialApp(
          key: ValueKey(api),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: NutritionScreen(api: api, store: f.store),
        );
    try {
      final loading = _SlowFoodApi(hold: true);
      await tester.pumpWidget(page(loading));
      await tester.pump();
      expect(find.text(l10n.nutritionNoTargets), findsNothing,
          reason: 'still loading');
      loading.gate.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text(l10n.nutritionNoTargets), findsNothing,
          reason: 'offline');

      await tester.pumpWidget(page(_NoMetricsApi()));
      await pumpUntil(tester,
          () => find.text(l10n.nutritionNoTargets).evaluate().isNotEmpty,
          describe: 'the prompt, once the read says nothing is set');
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('targets-unset state offers a route to Body metrics, not the web',
      (tester) async {
    // The copy used to tell mobile users to go and fill their body metrics
    // in on the WEB app, three taps after SettingsBodyMetricsScreen shipped
    // here. The empty state is now the way in.
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    registerActivePreferences(prefs);
    final f = await _store('targets_');
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      final l10n = lookupAppLocalizations(const Locale('en'));
      expect(find.text(l10n.nutritionNoTargets), findsOneWidget);

      await tester.tap(find.text(l10n.nutritionAddBodyMetrics));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsBodyMetricsScreen), findsOneWidget);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a logged meal shows under its slot with calories',
      (tester) async {
    final f = await _store('list_');
    await tester.runAsync(() => f.store.createLocal(
          startedAt: DateTime.now(),
          itemName: 'Oats',
          mealSlot: 'breakfast',
          calories: 350,
          proteinG: 12,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      expect(find.text('Breakfast'), findsOneWidget);
      expect(find.text('Oats'), findsOneWidget);
      // 350 kcal shows twice: the calories ring centre + the meal-row value.
      expect(find.text('350'), findsNWidgets(2));
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  // Issue #666 U8, mobile half: the food entry is the app's most frequently
  // deleted row and is re-typed in seconds, so it dropped its confirm for a
  // deferred, undoable delete (decisions § 514). These three tests replace the
  // confirm / cancel / confirm-then-remove trio that pinned the old shape.
  testWidgets('deleting an entry offers Undo and does NOT touch the store',
      (tester) async {
    final f = await _store('del_defer_');
    await tester.runAsync(() => f.store.createLocal(
          startedAt: DateTime.now(),
          itemName: 'Oats',
          mealSlot: 'breakfast',
          calories: 350,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      expect(find.text('Oats'), findsOneWidget);

      await _tapDelete(tester);
      await tester.pump();

      expect(find.byType(AlertDialog), findsNothing,
          reason: 'confirm and undo are alternatives, not partners');
      expect(find.text('Oats'), findsNothing, reason: 'it leaves the list now');
      expect(find.text('Oats removed'), findsOneWidget);
      expect(f.store.rows.length, 1,
          reason: 'nothing is destroyed while undo is on offer');
      await _closeUndoWindow(tester);
      await _pumpUntil(tester, () => f.store.rows.isEmpty,
          describe: 'the deferred delete to commit');
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('Undo puts the entry back with its stored row untouched',
      (tester) async {
    final f = await _store('del_undo_');
    await tester.runAsync(() => f.store.createLocal(
          startedAt: DateTime.now(),
          itemName: 'Oats',
          mealSlot: 'breakfast',
          calories: 350,
        ));
    final before = Map<String, dynamic>.from(f.store.rows.single);
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      await _tapDelete(tester);
      await tester.pump();
      await tester.tap(find.text('Undo'));
      await tester.pump();

      expect(find.text('Oats'), findsOneWidget);
      expect(f.store.rows.single, before,
          reason: 'the row comes back byte-identical — it never left');
      // The window is cancelled, so no timer is left to drain.
      await tester.pump(const Duration(seconds: 9));
      expect(f.store.rows.length, 1);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('the window closing commits the delete for real', (tester) async {
    final f = await _store('del_commit_');
    await tester.runAsync(() => f.store.createLocal(
          startedAt: DateTime.now(),
          itemName: 'Oats',
          mealSlot: 'breakfast',
          calories: 350,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      await _tapDelete(tester);
      await tester.pump();
      await _closeUndoWindow(tester);
      await _pumpUntil(tester, () => f.store.rows.isEmpty,
          describe: 'the deferred delete to commit');
      expect(find.text('Oats'), findsNothing);
      expect(f.store.rows.length, 0);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a failed commit restores the entry and surfaces a banner',
      (tester) async {
    final dir =
        Directory.systemTemp.createTempSync('nutrition_screen_del_fail_');
    final store = _ThrowingDeleteFoodStore();
    await store.init(overrideDirectory: dir);
    await tester.runAsync(() => store.createLocal(
          startedAt: DateTime.now(),
          itemName: 'Oats',
          mealSlot: 'breakfast',
          calories: 350,
        ));
    try {
      await tester.pumpWidget(_app(store));
      await tester.pump();

      await _tapDelete(tester);
      await tester.pump();
      expect(find.text('Oats'), findsNothing);

      // Let the window close so the commit runs and throws.
      await _closeUndoWindow(tester);
      await tester.pump();

      // A list must never claim a row is gone while the store still holds it.
      expect(find.text('Oats'), findsOneWidget);
      expect(
        find.textContaining("Couldn’t delete the entry"),
        findsOneWidget,
      );
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      dir.deleteSync(recursive: true);
    }
  });

  // #501: each autofocus name-entry dialog must release focus on dismissal so
  // a later plain delete confirmation (which has no text field) can't resurface
  // the soft keyboard. The keyboard resurface is a platform-IME behaviour the
  // widget-test harness can't simulate (focus restoration already moves primary
  // focus off the disposed TextField), so this source-level guard pins the fix
  // at its root — both dialogs unfocus after their showDialog await.
  test('#501: every autofocus name dialog unfocuses on dismissal', () {
    final src =
        File('lib/screens/nutrition_screen.dart').readAsStringSync();
    final autofocusCount = 'autofocus: true'.allMatches(src).length;
    final unfocusCount =
        'FocusManager.instance.primaryFocus?.unfocus();'.allMatches(src).length;
    expect(
      unfocusCount,
      greaterThanOrEqualTo(autofocusCount),
      reason:
          'each of the $autofocusCount autofocus TextField dialogs must release '
          'focus on dismissal (found $unfocusCount unfocus calls) — see #501',
    );
  });

  testWidgets('name dialog dismiss releases focus before the delete affordance',
      (tester) async {
    final f = await _store('focus_leak_');
    final pp = Directory.systemTemp.createTempSync('nutrition_focus_pp_');
    PathProviderPlatform.instance = _FakePathProvider(pp);
    await tester.runAsync(() => f.store.createLocal(
          startedAt: DateTime.now(),
          itemName: 'Oats',
          mealSlot: 'breakfast',
          calories: 350,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();

      // Open the autofocus name-entry dialog — its TextField grabs focus and
      // raises the soft keyboard.
      await _pickFromMenu(tester, 'Save as meal');
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsWidgets);
      expect(tester.testTextInput.isVisible, isTrue);

      // Cancel it. The fix unfocuses on dismissal.
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      expect(FocusManager.instance.primaryFocus?.context?.widget,
          isNot(isA<EditableText>()));

      // Now the delete interaction must not bring the keyboard back. It is an
      // undo pill rather than a confirm dialog since round 13, but the
      // property this test exists for is unchanged: the field-less surface
      // that follows a dismissed name dialog must not resurface the IME.
      await _tapDelete(tester);
      await tester.pump();
      expect(find.text('Oats removed'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(tester.testTextInput.isVisible, isFalse);

      await tester.tap(find.text('Undo'));
      await tester.pump();
    } finally {
      f.dir.deleteSync(recursive: true);
      pp.deleteSync(recursive: true);
    }
  });

  // The extended-nutrient day roll-up (web parity, decisions §616). The
  // coverage contract is the point of the section, not decoration: a nutrient
  // no entry reported is absent rather than shown as a zero, and a total only
  // some entries reported is prefixed "at least" with its `remaining` withheld.
  testWidgets('the nutrients section self-hides when nothing reports one',
      (tester) async {
    final f = await _store('nutrients_hidden_');
    await tester.runAsync(() => f.store.createLocal(
          startedAt: DateTime.now(),
          itemName: 'Oats',
          mealSlot: 'breakfast',
          calories: 350,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      expect(find.text('Nutrients'), findsNothing);
      expect(find.text('Sodium'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a fully-covered nutrient renders its total flat',
      (tester) async {
    final f = await _store('nutrients_full_');
    await tester.runAsync(() => f.store.createLocal(
          startedAt: DateTime.now(),
          itemName: 'Soup',
          mealSlot: 'lunch',
          calories: 200,
          sodiumMg: 650,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      expect(find.text('Nutrients'), findsOneWidget);
      expect(find.text('Sodium'), findsOneWidget);
      // No body metrics here, so only the flat sodium ceiling resolves.
      expect(find.text('650 / 2300 mg'), findsOneWidget);
      expect(find.text('1650 mg left'), findsOneWidget);
      expect(find.textContaining('at least'), findsNothing);
      // A nutrient no entry reported is absent, not a zero row.
      expect(find.text('Fiber'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('partial coverage says "at least" and withholds remaining',
      (tester) async {
    final f = await _store('nutrients_partial_');
    await tester.runAsync(() async {
      await f.store.createLocal(
        startedAt: DateTime.now(),
        itemName: 'Soup',
        mealSlot: 'lunch',
        calories: 200,
        sodiumMg: 650,
      );
      await f.store.createLocal(
        startedAt: DateTime.now(),
        itemName: 'Mystery bar',
        mealSlot: 'snack',
        calories: 180,
      );
    });
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      expect(find.text('at least 650 / 2300 mg'), findsOneWidget);
      expect(find.text('1650 mg left'), findsNothing,
          reason: 'the unreported entry could have consumed all the headroom');
      expect(find.text('No daily target'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('an ungraded nutrient reports its total and says so',
      (tester) async {
    final f = await _store('nutrients_ungraded_');
    await tester.runAsync(() => f.store.createLocal(
          startedAt: DateTime.now(),
          itemName: 'Yoghurt',
          mealSlot: 'snack',
          calories: 120,
          sugarG: 12.5,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      expect(find.text('Sugar'), findsOneWidget);
      expect(find.text('12.5 g'), findsOneWidget);
      expect(find.text('No daily target'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets(
      'water card states the goal and what is left in one unit, litres',
      (tester) async {
    final f = await _store('water_target_');
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      // Offline (no body weight) → flat 2 L goal, nothing drunk yet.
      expect(find.text('0 / 2 L'), findsOneWidget);
      expect(find.text('2 L left'), findsOneWidget);
      await tester.tap(find.byTooltip('Add water'));
      await _pumpUntil(tester, () => tester.any(find.text('1.75 L left')),
          describe: 'the remaining chip to drop by one 250 ml unit');
      expect(find.text('0.25 / 2 L'), findsOneWidget);
      expect(find.textContaining('ml left'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('water tracker increments by a 250 ml unit', (tester) async {
    final f = await _store('water_');
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      expect(find.text('0 × 250 ml'), findsOneWidget);
      await tester.tap(find.byTooltip('Add water'));
      await _pumpUntil(tester, () => tester.any(find.text('1 × 250 ml')),
          describe: 'the water count to reach one unit');
      expect(find.text('1 × 250 ml'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  // Save as meal is single-flight (`_savingMeal`), and the guard lets go once
  // the write lands.
  testWidgets('Save as meal saves once and can be picked again after',
      (tester) async {
    final f = await _store('save_meal_');
    final pp = Directory.systemTemp.createTempSync('nutrition_pp_');
    PathProviderPlatform.instance = _FakePathProvider(pp);
    await tester.runAsync(() => f.store.createLocal(
          startedAt: DateTime.now(),
          itemName: 'Oats',
          mealSlot: 'breakfast',
          calories: 350,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();

      await _pickFromMenu(tester, 'Save as meal');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'My breakfast');

      // The whole save (createLocal file I/O after the confirm) is anchored to
      // the zone the confirm fires in, so it must run under runAsync.
      final confirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Save meal'),
      );
      await tester.runAsync(() async {
        await tester.tap(confirm);
      });
      // `find.text` also matches the dialog's own EditableText, so polling the
      // typed name alone passes before the save has even started: wait for the
      // row on disk.
      final templateDir = Directory('${pp.path}/meal_templates');
      await _pumpUntil(
          tester,
          () =>
              templateDir.existsSync() &&
              templateDir
                  .listSync()
                  .whereType<File>()
                  .any((e) =>
                      e.path.endsWith('.json') &&
                      !e.path.endsWith('index.json')),
          describe: 'the meal template to land on disk');
      await tester.pumpAndSettle();

      // Saved exactly once: the template section shows the one row. The guard
      // released in `finally`, so the menu opens the dialog again.
      expect(find.text('My breakfast'), findsOneWidget);
      await _pumpUntil(tester, () => find.text('Meal template saved.').evaluate().isNotEmpty,
          describe: 'the save to finish');
      await _pickFromMenu(tester, 'Save as meal');
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
      pp.deleteSync(recursive: true);
    }
  });
}

/// The exercise add-on's day + kind selection, pulled out of the screen.
/// Regression: the filter compared against `'gym'`, a kind the `activities`
/// view never emits (its gym branch is `'lift'`), so every strength session
/// was dropped and contributed zero calories and zero hydration minutes.
/// The macro rings' own rendering, which has nothing to do with the day
/// reduction it used to be grouped under (that moved to
/// `exercise_day_test.dart` with the helper).
void _ringRenderingTests() {
  testWidgets(
      'the macro-ring value stays inside the 56 px arc at 2x text scale '
      '(issue #666 V12)', (tester) async {
    final f = await _store('ringscale_');
    await tester.runAsync(() async {
      await f.store.createLocal(
        startedAt: DateTime.now(),
        itemName: 'Big day',
        mealSlot: 'dinner',
        calories: 2450,
      );
    });
    try {
      final value = find.ancestor(
          of: find.text('2450'), matching: find.byType(FittedBox));

      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      final at1x = tester.getSize(value.first);

      await tester.pumpWidget(_app(f.store, textScale: 2.0));
      await tester.pump();
      // Pre-fix a four-digit calorie count needed 98 px inside the 56 px ring
      // and was wrapped and cropped there.
      final at2x = tester.getSize(value.first);
      expect(at2x.width, lessThanOrEqualTo(56));
      expect(at2x.height, lessThanOrEqualTo(56));
      expect(at2x.width, greaterThanOrEqualTo(at1x.width));
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });
}

/// The `?date=` day stepper web `/nutrition` gained on 2026-08-13, mirrored.
/// The load-bearing half is that back-filled logging stamps the VIEWED day —
/// a stepper that lets a runner review yesterday but silently logs to today
/// would be worse than no stepper at all.
void _diaryDayTests() {
  DateTime yesterdayNoon() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day - 1, 12);
  }

  bool sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  testWidgets('today cannot step forward and shows no back-fill hint',
      (tester) async {
    final f = await _store('day_today_');
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Anything you log here is added to this day.'),
          findsNothing);
      final next = tester.widget<IconButton>(find.ancestor(
          of: find.byTooltip('Next day'), matching: find.byType(IconButton)));
      expect(next.onPressed, isNull);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('an entry dated tomorrow opens tomorrow, and no day past it',
      (tester) async {
    final f = await _store('day_ahead_');
    final n = DateTime.now();
    await tester.runAsync(() => f.store.createLocal(
          startedAt: DateTime(n.year, n.month, n.day + 1, 8),
          itemName: 'Race breakfast',
          mealSlot: 'breakfast',
          calories: 500,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      expect(find.text('Race breakfast'), findsNothing);
      await tester.tap(find.byTooltip('Next day'));
      await tester.pump();
      expect(find.text('Race breakfast'), findsOneWidget);
      final next = tester.widget<IconButton>(find.ancestor(
          of: find.byTooltip('Next day'), matching: find.byType(IconButton)));
      expect(next.onPressed, isNull);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('stepping back shows yesterday, its entries, and the hint',
      (tester) async {
    final f = await _store('day_back_');
    await tester.runAsync(() => f.store.createLocal(
          startedAt: yesterdayNoon(),
          itemName: 'Leftovers',
          mealSlot: 'dinner',
          calories: 700,
        ));
    await tester.runAsync(() => f.store.createLocal(
          startedAt: DateTime.now(),
          itemName: 'Oats',
          mealSlot: 'breakfast',
          calories: 350,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      expect(find.text('Oats'), findsOneWidget);
      expect(find.text('Leftovers'), findsNothing);

      await tester.tap(find.byTooltip('Previous day'));
      await tester.pump();
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Leftovers'), findsOneWidget);
      expect(find.text('Oats'), findsNothing);
      expect(find.text('Anything you log here is added to this day.'),
          findsOneWidget);
      final next = tester.widget<IconButton>(find.ancestor(
          of: find.byTooltip('Next day'), matching: find.byType(IconButton)));
      expect(next.onPressed, isNotNull);

      await tester.tap(find.text('Today'));
      await tester.pump();
      expect(find.text('Oats'), findsOneWidget);
      expect(find.text('Leftovers'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a past day with nothing logged says so, not "no food today"',
      (tester) async {
    final f = await _store('day_empty_');
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pump();
      expect(find.text('Nothing logged on this day.'), findsOneWidget);
      expect(find.text('No food logged today'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  const empty = 'Nothing logged on this day.';
  const loadFailed = "Couldn't load this day's food.";
  const offline = 'Offline — showing saved entries';

  /// Waits for today to be fully read, so a step back starts from settled.
  Future<void> openToday(
      WidgetTester tester, _DiaryApi api, LocalFoodStore store) async {
    await tester.pumpWidget(_signedIn(api, store));
    await _pumpUntil(tester, () => tester.any(find.textContaining('/ 2560 kcal')),
        describe: "today's base goal");
  }

  /// Steps back to the first day outside the week today's read answered.
  Future<void> stepToUnreadDay(WidgetTester tester) async {
    for (var i = 0; i < 7; i++) {
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pump();
    }
  }

  testWidgets('a day still loading is not called empty, nor counted as 0',
      (tester) async {
    final f = await _store('day_loading_');
    final api = _DiaryApi(runDaysAgo: 30);
    final hold = Completer<void>();
    for (var i = 1; i <= 7; i++) {
      api.heldFood[_DiaryApi.isoAgo(i)] = hold;
    }
    try {
      await openToday(tester, api, f.store);
      await stepToUnreadDay(tester);
      expect(find.text(empty), findsNothing);
      expect(find.text(loadFailed), findsNothing);
      expect(find.byType(ListSkeleton), findsOneWidget);
      expect(find.text('0'), findsNothing);

      hold.complete();
      await _pumpUntil(tester, () => tester.any(find.text(empty)),
          describe: 'the day to be called empty once the account said so');
      expect(find.byType(ListSkeleton), findsNothing);
      expect(find.text('0'), findsNWidgets(4));
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a day that could not be read says so, and Retry reads it',
      (tester) async {
    final f = await _store('day_failed_');
    final api = _DiaryApi(runDaysAgo: 30);
    try {
      await openToday(tester, api, f.store);
      api.failFood = true;
      await stepToUnreadDay(tester);
      await _pumpUntil(tester, () => tester.any(find.text(loadFailed)),
          describe: 'the failed read to show');
      expect(find.text(empty), findsNothing);
      expect(find.text('0'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Log food'), findsOneWidget);

      api.failFood = false;
      await tester.ensureVisible(find.text('Retry'));
      await tester.tap(find.text('Retry'));
      await _pumpUntil(tester, () => tester.any(find.text(empty)),
          describe: 'the retried read to answer');
      expect(find.text(loadFailed), findsNothing);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a day already read stays readable when a later read fails',
      (tester) async {
    final f = await _store('day_answered_');
    final api = _DiaryApi(runDaysAgo: 30);
    try {
      await openToday(tester, api, f.store);
      api.failFood = true;
      await tester.tap(find.byTooltip('Previous day'));
      await _pumpUntil(tester, () => tester.any(find.text(offline)),
          describe: 'the failed read to land');
      expect(find.text(empty), findsOneWidget,
          reason: "today's read covered the week up to today");
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('rows held on the phone show while a day loads and when it fails',
      (tester) async {
    final f = await _store('day_held_');
    final api = _DiaryApi(runDaysAgo: 30);
    final hold = api.heldFood[_DiaryApi.isoAgo(0)] = Completer<void>();
    await tester.runAsync(() => f.store.createLocal(
          startedAt: _DiaryApi.noon(0),
          itemName: 'Leftovers',
          mealSlot: 'dinner',
          calories: 700,
        ));
    try {
      await tester.pumpWidget(_signedIn(api, f.store));
      await tester.pump();
      expect(find.text('Leftovers'), findsOneWidget);
      expect(find.text('700'), findsWidgets);
      expect(find.byType(ListSkeleton), findsNothing);

      api.failFood = true;
      hold.complete();
      await _pumpUntil(tester, () => tester.any(find.text(loadFailed)),
          describe: 'the failed read to show');
      expect(find.text('Leftovers'), findsOneWidget);
      expect(
          tester.getTopLeft(find.text(loadFailed)).dy <
              tester.getTopLeft(find.text('Leftovers')).dy,
          isTrue);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets("a day held only in part does not pass for the whole day's total",
      (tester) async {
    const partial = 'Totals count only the food saved on this phone.';
    final f = await _store('day_partial_');
    final api = _DiaryApi(runDaysAgo: 30);
    final hold = Completer<void>();
    for (var i = 1; i <= 7; i++) {
      api.heldFood[_DiaryApi.isoAgo(i)] = hold;
    }
    await tester.runAsync(() => f.store.createLocal(
          startedAt: _DiaryApi.noon(7),
          itemName: 'Leftovers',
          mealSlot: 'dinner',
          calories: 700,
        ));
    try {
      await openToday(tester, api, f.store);
      expect(find.text(partial), findsNothing);
      expect(find.text('2560 kcal left'), findsOneWidget);

      await stepToUnreadDay(tester);
      expect(find.text(partial), findsOneWidget);
      expect(find.textContaining('kcal left'), findsNothing);

      hold.complete();
      await _pumpUntil(tester, () => tester.any(find.text('1860 kcal left')),
          describe: 'the whole day, once the account answered');
      expect(find.text(partial), findsNothing);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets("a new day does not borrow the last one's goal while it loads",
      (tester) async {
    final f = await _store('day_goal_');
    final api = _DiaryApi(runDaysAgo: 0);
    final hold = api.heldFood[_DiaryApi.isoAgo(1)] = Completer<void>();
    try {
      await tester.pumpWidget(_signedIn(api, f.store));
      await _pumpUntil(
          tester, () => tester.any(find.textContaining('/ 3285 kcal')),
          describe: "today's goal, raised by today's run");
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pump();
      expect(find.textContaining('/ 3285 kcal'), findsNothing);
      expect(find.textContaining('725 kcal burned'), findsNothing);

      hold.complete();
      await _pumpUntil(
          tester, () => tester.any(find.textContaining('/ 2560 kcal')),
          describe: "yesterday's own goal");
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('an answer for a day already left does not replace this one',
      (tester) async {
    final f = await _store('day_late_');
    final api = _DiaryApi(runDaysAgo: 0);
    final late = api.heldActivities[_DiaryApi.isoAgo(0)] = Completer<void>();
    try {
      await tester.pumpWidget(_signedIn(api, f.store));
      await _pumpUntil(
          tester, () => api.activityReads.contains(_DiaryApi.isoAgo(0)),
          describe: "today's workouts to be asked for");
      await tester.tap(find.byTooltip('Previous day'));
      await _pumpUntil(
          tester, () => tester.any(find.textContaining('/ 2560 kcal')),
          describe: "yesterday's goal");
      late.complete();
      for (var i = 0; i < 5; i++) {
        await tester.pump();
      }
      expect(find.textContaining('/ 2560 kcal'), findsOneWidget);
      expect(find.textContaining('/ 3285 kcal'), findsNothing);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a failure for a day already left does not mark this one offline',
      (tester) async {
    final f = await _store('day_late_fail_');
    final api = _DiaryApi(runDaysAgo: 30);
    final late = api.heldFood[_DiaryApi.isoAgo(0)] = Completer<void>();
    try {
      await tester.pumpWidget(_signedIn(api, f.store));
      await tester.pump();
      await tester.tap(find.byTooltip('Previous day'));
      await _pumpUntil(
          tester, () => tester.any(find.textContaining('/ 2560 kcal')),
          describe: "yesterday's goal");
      late.completeError(StateError('offline'));
      for (var i = 0; i < 5; i++) {
        await tester.pump();
      }
      expect(find.text(offline), findsNothing);
      expect(find.text(empty), findsOneWidget);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets("a day's workout counts towards its goal however much was logged "
      'since', (tester) async {
    final f = await _store('day_burn_');
    try {
      await tester.pumpWidget(_signedIn(_DiaryApi(runDaysAgo: 1), f.store));
      await _pumpUntil(
          tester, () => tester.any(find.textContaining('/ 2560 kcal')),
          describe: "today's base goal");
      await tester.tap(find.byTooltip('Previous day'));
      await _pumpUntil(tester,
          () => tester.any(find.text('Goal 2560 + 725 kcal burned that day')),
          describe: "yesterday's run to be added to its goal");
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a goal missing its workouts says so, and Retry adds them',
      (tester) async {
    const missing = "Couldn't load this day's workouts. "
        "Your calorie and water goals don't count them.";
    final f = await _store('day_burn_failed_');
    final api = _DiaryApi(runDaysAgo: 0);
    final today = _DiaryApi.isoAgo(0);
    api.failActivities.add(today);
    try {
      await openToday(tester, api, f.store);
      expect(find.text(missing), findsOneWidget);
      expect(find.text('No food logged today'), findsOneWidget,
          reason: 'the food read answered');

      await tester.tap(find.byTooltip('Previous day'));
      await tester.pump();
      await _pumpUntil(
          tester, () => tester.any(find.textContaining('/ 2560 kcal')),
          describe: "yesterday's goal");
      expect(find.text(missing), findsNothing,
          reason: "yesterday's workouts were read, and there were none");

      await tester.tap(find.byTooltip('Next day'));
      await _pumpUntil(tester, () => tester.any(find.text(missing)),
          describe: "today's workouts to fail again");
      api.failActivities.clear();
      await tester.tap(find.text('Retry'));
      await _pumpUntil(tester,
          () => tester.any(find.text('Goal 2560 + 725 kcal burned today')),
          describe: "the retried read to add today's run");
      expect(find.text(missing), findsNothing);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets("one account's goal and read days do not stand for the next's",
      (tester) async {
    final f = await _store('account_switch_');
    final api = _DiaryApi(runDaysAgo: 0);
    try {
      await tester.pumpWidget(_signedIn(api, f.store));
      await _pumpUntil(
          tester, () => tester.any(find.textContaining('/ 3285 kcal')),
          describe: "the first account's goal");
      expect(find.text(empty), findsNothing);

      api.failFood = true;
      api.switchTo(null);
      await tester.pump();
      api.switchTo('u2');
      await _pumpUntil(tester, () => api.failedFoodReads > 0,
          describe: "the second account's own read");
      await _pumpUntil(tester, () => tester.any(find.text(loadFailed)),
          describe: 'its failure to show');
      expect(find.textContaining('/ 3285 kcal'), findsNothing);
      expect(find.text('No food logged today'), findsNothing);
      expect(find.text('0'), findsNothing);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a read the last account left in flight answers nothing here',
      (tester) async {
    final f = await _store('account_late_');
    final api = _DiaryApi(runDaysAgo: 0);
    final today = _DiaryApi.isoAgo(0);
    final late = api.heldFood[today] = Completer<void>();
    try {
      await tester.pumpWidget(_signedIn(api, f.store));
      await tester.pump();
      final next = api.heldFood[today] = Completer<void>();
      api.switchTo('u2');
      await tester.pump();
      late.complete();
      await tester.pump();
      await pumpUntilStoreWritesSettle(tester);
      for (var i = 0; i < 5; i++) {
        await tester.pump();
      }
      expect(find.text('No food logged today'), findsNothing);
      expect(find.byType(ListSkeleton), findsOneWidget);
      expect(api.activityReads, isEmpty);

      next.complete();
      await _pumpUntil(
          tester, () => tester.any(find.textContaining('/ 3285 kcal')),
          describe: "the new account's own goal");
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets("one account's saved meals leave with it", (tester) async {
    final f = await _store('account_meals_');
    final pp = Directory.systemTemp.createTempSync('nutrition_account_pp_');
    PathProviderPlatform.instance = _FakePathProvider(pp);
    await tester.runAsync(() async {
      final saved = LocalMealTemplateStore();
      await saved.init();
      await saved.createLocal(name: 'Race morning', items: const []);
      await saved.debugWritesSettled();
    });
    final api = _DiaryApi(runDaysAgo: 0)..failFood = true;
    try {
      await tester.pumpWidget(_signedIn(api, f.store));
      await _pumpUntil(tester, () => tester.any(find.text('Race morning')),
          describe: "the first account's saved meal");
      api.switchTo(null);
      await _pumpUntil(tester, () => !tester.any(find.text('Race morning')),
          describe: 'the saved meal to go');
      api.switchTo('u2');
      await tester.pump();
      expect(find.text('Race morning'), findsNothing);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
      pp.deleteSync(recursive: true);
    }
  });

  testWidgets('the water count is per viewed day, not one shared counter',
      (tester) async {
    final f = await _store('day_water_');
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      await tester.tap(find.byTooltip('Add water'));
      await _pumpUntil(tester, () => tester.any(find.text('1 × 250 ml')),
          describe: "today's water count to reach one unit");
      expect(find.text('1 × 250 ml'), findsOneWidget);

      await tester.tap(find.byTooltip('Previous day'));
      await _pumpUntil(tester, () => tester.any(find.text('0 × 250 ml')),
          describe: "the previous day's own water count to load");
      expect(find.text('0 × 250 ml'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('the composer opened on a past day is titled with that day',
      (tester) async {
    final f = await _store('day_sheet_');
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pump();
      await _openLogFood(tester);
      expect(find.byType(NutritionLogSheet), findsOneWidget);
      // Not the plain "Log food" title the today path uses.
      expect(
        find.descendant(
            of: find.byType(AppBar), matching: find.text('Log food')),
        findsNothing,
      );
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  // The pre-existing bug this pins (followups, 2026-08-18): `initState` called
  // `loadAll()` instead of `init()`, so both owned stores had a null `dir` and
  // every save died on `dir!`. The row still landed in `rowsById`, so a test
  // asserting `find.text('My breakfast')` went green over a save that reached
  // neither disk nor the server. Assert the DISK, not the list.
  testWidgets('Save as meal persists the template to disk, not just memory',
      (tester) async {
    final f = await _store('save_meal_disk_');
    final pp = Directory.systemTemp.createTempSync('nutrition_disk_pp_');
    PathProviderPlatform.instance = _FakePathProvider(pp);
    await tester.runAsync(() => f.store.createLocal(
          startedAt: DateTime.now(),
          itemName: 'Oats',
          mealSlot: 'breakfast',
          calories: 350,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();

      await _pickFromMenu(tester, 'Save as meal');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'My breakfast');
      final confirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Save meal'),
      );
      await tester.runAsync(() async {
        await tester.tap(confirm);
      });
      // Poll the DISK, not the list: the row is installed in memory (and so
      // renders) before `writeJsonAtomic` renames its `.tmp` sibling into
      // place, which is exactly why a list assertion proves nothing here.
      final templateDir = Directory('${pp.path}/meal_templates');
      List<String> writtenRows() => templateDir.existsSync()
          ? templateDir
              .listSync()
              .whereType<File>()
              .where((e) =>
                  e.path.endsWith('.json') && !e.path.endsWith('index.json'))
              .map((e) => e.readAsStringSync())
              .toList()
          : <String>[];
      await _pumpUntil(tester, () => writtenRows().isNotEmpty,
          describe: 'the saved meal template to land on disk');
      await tester.pumpAndSettle();

      final written = writtenRows();
      expect(written, hasLength(1),
          reason: 'the saved meal must be on disk, not only in the list');
      expect(written.single, contains('My breakfast'));
      expect(find.text('My breakfast'), findsOneWidget);

      // No save-failed banner: the screen reports what actually happened.
      expect(find.textContaining('save the template'), findsNothing);

      await tester.pump(const Duration(seconds: 5));
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
      pp.deleteSync(recursive: true);
    }
  });

  testWidgets('logging a saved meal on a past day stamps that day',
      (tester) async {
    final f = await _store('day_tmpl_');
    final pp = Directory.systemTemp.createTempSync('nutrition_day_tmpl_pp_');
    PathProviderPlatform.instance = _FakePathProvider(pp);
    await tester.runAsync(() => f.store.createLocal(
          startedAt: yesterdayNoon(),
          itemName: 'Leftovers',
          mealSlot: 'dinner',
          calories: 700,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pump();

      await _pickFromMenu(tester, 'Save as meal');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Dinner again');
      await tester.runAsync(() async {
        await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, 'Save meal'),
        ));
      });
      await _pumpUntil(tester, () => _storedUnder(pp, 'meal_templates'),
          describe: 'the saved template to be written to disk');
      await tester.pumpAndSettle();

      // The hub's FAB floats over the list's last rows; scroll the saved
      // card's Log clear of it, as a person would.
      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(TextButton, 'Log'));
      });
      await _pumpUntil(tester, () => f.store.rows.length == 2,
          describe: "the template's entries to be logged");
      // The row list is not the write: `persist` installs the row in memory
      // BEFORE `writeJsonAtomic`, so the predicate above returns mid-write and
      // this file's `finally` deletes the temp dir under it. `OfflineSyncStore`
      // ships the probe for exactly this (decisions § 723, § 1072).
      await tester.runAsync(() => f.store.debugWritesSettled());
      await tester.pumpAndSettle();

      final stamps = [
        for (final r in f.store.rows)
          DateTime.parse(r['started_at'] as String).toLocal(),
      ];
      expect(stamps.every((s) => sameDay(s, yesterdayNoon())), isTrue,
          reason: 'a back-filled template must land on the viewed day: $stamps');

      await tester.pump(const Duration(seconds: 5));
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
      pp.deleteSync(recursive: true);
    }
  });

  testWidgets('logging a saved recipe on a past day stamps that day',
      (tester) async {
    final f = await _store('day_recipe_');
    final pp = Directory.systemTemp.createTempSync('nutrition_day_recipe_pp_');
    PathProviderPlatform.instance = _FakePathProvider(pp);
    await tester.runAsync(() => f.store.createLocal(
          startedAt: yesterdayNoon(),
          itemName: 'Leftovers',
          mealSlot: 'dinner',
          calories: 700,
        ));
    try {
      await tester.pumpWidget(_app(f.store));
      await tester.pump();
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pump();

      await _pickFromMenu(tester, 'Save as recipe');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'Big pot');
      await tester.runAsync(() async {
        await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, 'Save recipe'),
        ));
      });
      await _pumpUntil(tester, () => _storedUnder(pp, 'recipes'),
          describe: 'the saved recipe to be written to disk');
      await tester.pumpAndSettle();

      // The hub's FAB floats over the list's last rows; scroll the saved
      // card's Log clear of it, as a person would.
      await tester.drag(find.byType(ListView).first, const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(TextButton, 'Log'));
      });
      await _pumpUntil(tester, () => f.store.rows.length == 2,
          describe: "the recipe's servings to be logged");
      await tester.runAsync(() => f.store.debugWritesSettled());
      await tester.pumpAndSettle();

      final stamps = [
        for (final r in f.store.rows)
          DateTime.parse(r['started_at'] as String).toLocal(),
      ];
      expect(stamps.every((s) => sameDay(s, yesterdayNoon())), isTrue,
          reason: 'a back-filled recipe must land on the viewed day: $stamps');

      await tester.pump(const Duration(seconds: 5));
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
      pp.deleteSync(recursive: true);
    }
  });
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
}

/// A signed-in runner with body metrics on file (a 2560 kcal base goal) and a
/// 10 km run [runDaysAgo] days back, under more newer meals than a
/// newest-N read of the timeline reaches past.
class _DiaryApi extends ApiClient {
  _DiaryApi({required this.runDaysAgo});

  final int runDaysAgo;

  /// Reads parked until completed, by the day they are for.
  final Map<String, Completer<void>> heldFood = {};
  final Map<String, Completer<void>> heldActivities = {};
  final Set<String> activityReads = {};
  final Set<String> failActivities = {};
  bool failFood = false;
  bool failProfile = false;

  /// The signed-in account, changed on the one client as the app does it.
  String? uid = 'u1';
  final _authUsers = StreamController<String?>.broadcast();

  @override
  Stream<String?> get authUserChanges => _authUsers.stream;

  void switchTo(String? user) {
    uid = user;
    _authUsers.add(user);
  }
  int failedFoodReads = 0;

  static String isoAgo(int daysAgo) => isoDateOf(noon(daysAgo));

  static String _lastDayBefore(DateTime end) =>
      isoDateOf(DateTime(end.year, end.month, end.day - 1));

  static DateTime noon(int daysAgo) {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day - daysAgo, 12);
  }

  late final List<ActivityRow> _activities = [
    for (var i = 0; i < 60; i++)
      ActivityRow(
        id: 'm$i',
        kind: ActivityRow.kindMeal,
        startedAt: noon(0),
        summary: const {},
      ),
    ActivityRow(
      id: 'r1',
      kind: ActivityRow.kindRun,
      startedAt: noon(runDaysAgo),
      summary: const {'distance_m': 10000},
    ),
  ];

  @override
  String? get userId => uid;

  @override
  Future<bool> fetchHealthDataConsented() async => true;

  @override
  Future<List<FoodLogRow>> fetchFoodLog({
    required DateTime from,
    required DateTime to,
  }) async {
    await heldFood[_lastDayBefore(to)]?.future;
    if (failFood) {
      failedFoodReads++;
      throw StateError('offline');
    }
    return const [];
  }

  @override
  Future<double?> fetchLatestBodyWeightKg() async => 70;

  @override
  Future<UserProfileRow?> fetchMyProfile() async {
    if (failProfile) throw StateError('offline');
    return UserProfileRow(
      id: 'u1',
      profilePrivate: false,
      shadowHidden: false,
      heightCm: 175,
      gender: 'male',
      dateOfBirth: DateTime.utc(DateTime.now().year - 30, 1, 1),
      healthDataConsentAt: DateTime.utc(2026, 1, 1),
    );
  }

  @override
  Future<int?> fetchWaterIntake(String isoDay) async => 0;

  @override
  Future<List<ActivityRow>> fetchActivities({int limit = 100}) async =>
      _activities.take(limit).toList();

  @override
  Future<List<ActivityRow>> fetchActivitiesBetween({
    required DateTime from,
    required DateTime to,
  }) async {
    activityReads.add(_lastDayBefore(to));
    await heldActivities[_lastDayBefore(to)]?.future;
    if (failActivities.contains(_lastDayBefore(to))) {
      throw StateError('timeline read failed');
    }
    return [
      for (final a in _activities)
        if (!a.startedAt.isBefore(from) && a.startedAt.isBefore(to)) a,
    ];
  }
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
  }) async => const [];

  @override
  Future<double?> fetchLatestBodyWeightKg() async => null;

  @override
  Future<UserProfileRow?> fetchMyProfile() async => null;
}

/// A signed-in runner without health-data consent (decisions § 2514).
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
  setUpAll(() => initializeDateFormatting());

  Widget page(ApiClient api, LocalFoodStore store) => MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NutritionScreen(api: api, store: store),
      );

  testWidgets('the day\'s water is read from the account', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final f = await _store('server_water_');
    try {
      await tester.pumpWidget(page(_WaterApi(serverMl: 750), f.store));
      await _pumpUntil(tester, () => tester.any(find.text('3 × 250 ml')),
          describe: 'the account\'s count to show');
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a tap sends a change, not a total, and shows the account\'s '
      'answer', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final f = await _store('server_water_tap_');
    final api = _WaterApi(serverMl: 500)..elsewhere = 250;
    try {
      await tester.pumpWidget(page(api, f.store));
      await _pumpUntil(tester, () => tester.any(find.text('2 × 250 ml')),
          describe: 'the account\'s count to show');
      await tester.tap(find.byTooltip('Add water'));
      // The fake answers 250 ml more than the tap added, as another device
      // would: the screen shows the account's total, not its own guess.
      await _pumpUntil(tester, () => tester.any(find.text('4 × 250 ml')),
          describe: 'the account\'s total to replace the optimistic count');
      expect(api.adjusts, [
        [isoDateOf(DateTime.now()), 250]
      ]);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a refused tap puts the count back and says so', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final f = await _store('server_water_fail_');
    try {
      final api = _WaterApi(serverMl: 500)
        ..adjustError =
            const PostgrestException(message: 'day out of range', code: '22023');
      await tester.pumpWidget(page(api, f.store));
      await _pumpUntil(tester, () => tester.any(find.text('2 × 250 ml')),
          describe: 'the account\'s count to show');
      await tester.tap(find.byTooltip('Add water'));
      await _pumpUntil(
          tester,
          () => tester
              .any(find.text("Couldn’t save your water. Try again.")),
          describe: 'the failure banner');
      expect(find.text('2 × 250 ml'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a count that cannot be read says so instead of 0, and Retry '
      'reads it', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final f = await _store('server_water_unread_');
    final api = _WaterApi(serverMl: 500)..failRead = true;
    final failed = find.byKey(const Key('nutritionWaterLoadFailed'));
    try {
      await tester.pumpWidget(page(api, f.store));
      await _pumpUntil(tester, () => tester.any(failed),
          describe: 'the failed read to show');
      expect(find.textContaining('× 250 ml'), findsNothing);
      expect(find.text("Couldn't load your water for this day."),
          findsOneWidget);
      expect(find.byTooltip('Remove water'), findsNothing);
      api.failRead = false;
      final retry =
          find.descendant(of: failed, matching: find.text('Retry'));
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await _pumpUntil(tester, () => tester.any(find.text('2 × 250 ml')),
          describe: 'the account\'s count to show');
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  final waiting = find.byKey(const Key('nutritionWaterWaiting'));
  const banner = "Couldn’t save your water. Try again.";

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

  testWidgets('a tap made offline survives a restart with no signal and is '
      'sent once on resume', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final f = await _store('water_offline_');
    try {
      final before = _WaterApi(serverMl: 500);
      await tester.pumpWidget(page(before, f.store));
      await _pumpUntil(tester, () => tester.any(find.text('2 × 250 ml')),
          describe: 'the account\'s count to show');
      before.goOffline();
      await tester.tap(find.byTooltip('Add water'));
      await _pumpUntil(tester, () => tester.any(waiting),
          describe: 'the tap to be kept');
      expect(find.text('3 × 250 ml'), findsOneWidget);
      expect(find.text(banner), findsNothing);

      // A new client is a new process: only the phone's storage carries over.
      await tester.pumpWidget(const SizedBox());
      final api = _WaterApi(serverMl: 500)..goOffline();
      await tester.pumpWidget(page(api, f.store));
      await _pumpUntil(tester, () => tester.any(find.text('3 × 250 ml')),
          describe: 'the remembered count with the waiting tap');
      expect(waiting, findsOneWidget);

      api
        ..failRead = false
        ..adjustError = null;
      resume(tester);
      await _pumpUntil(tester, () => !tester.any(waiting),
          describe: 'the tap to be sent');
      expect(find.text('3 × 250 ml'), findsOneWidget);
      expect(api.serverMl, 750);
      final sent = api.ids.length;
      resume(tester);
      await tester.pump();
      await tester.pump();
      expect(api.ids.length, sent, reason: 'nothing is left to send');
      expect({...before.ids, ...api.ids}, hasLength(1));
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a tap whose reply was lost is sent again with the same id',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final f = await _store('water_lost_');
    final api = _WaterApi(serverMl: 500);
    try {
      await tester.pumpWidget(page(api, f.store));
      await _pumpUntil(tester, () => tester.any(find.text('2 × 250 ml')),
          describe: 'the account\'s count to show');
      api.loseReply = true;
      await tester.tap(find.byTooltip('Add water'));
      await _pumpUntil(tester, () => tester.any(waiting),
          describe: 'the tap to be kept');
      api.loseReply = false;
      resume(tester);
      await _pumpUntil(tester, () => !tester.any(waiting),
          describe: 'the tap to be sent again');
      expect(find.text('3 × 250 ml'), findsOneWidget);
      expect(api.ids, hasLength(2));
      expect(api.ids.toSet(), hasLength(1));
      expect(api.serverMl, 750);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('another account sees and sends none of the waiting taps',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final f = await _store('water_other_');
    try {
      final first = _WaterApi(serverMl: 500);
      await tester.pumpWidget(page(first, f.store));
      await _pumpUntil(tester, () => tester.any(find.text('2 × 250 ml')),
          describe: 'the account\'s count to show');
      first.goOffline();
      await tester.tap(find.byTooltip('Add water'));
      await _pumpUntil(tester, () => tester.any(waiting),
          describe: 'the tap to be kept');

      await tester.pumpWidget(const SizedBox());
      final second = _WaterApi(uid: 'u2')..goOffline();
      await tester.pumpWidget(page(second, f.store));
      await _pumpUntil(
          tester,
          () => tester
              .any(find.byKey(const Key('nutritionWaterLoadFailed'))),
          describe: 'the second account\'s unknown count');
      expect(waiting, findsNothing);
      expect(find.textContaining('× 250 ml'), findsNothing);
      expect(second.ids, isEmpty);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a tap on a day never read is kept and counted once it can be',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final f = await _store('water_unknown_');
    final api = _WaterApi(serverMl: 500)..goOffline();
    final failed = find.byKey(const Key('nutritionWaterLoadFailed'));
    try {
      await tester.pumpWidget(page(api, f.store));
      await _pumpUntil(tester, () => tester.any(failed),
          describe: 'the failed read to show');
      await tester.ensureVisible(find.byTooltip('Add water'));
      await tester.tap(find.byTooltip('Add water'));
      await _pumpUntil(tester, () => tester.any(waiting),
          describe: 'the tap to be kept');
      expect(find.textContaining('× 250 ml'), findsNothing);
      api
        ..failRead = false
        ..adjustError = null;
      resume(tester);
      await _pumpUntil(tester, () => tester.any(find.text('3 × 250 ml')),
          describe: 'the tap to be counted');
      expect(failed, findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a read that fails just after the move keeps the moved count',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'water_ml_u1_${waterDayKey(isoDateOf(DateTime.now()))}': 750,
    });
    final f = await _store('server_water_moved_unread_');
    final api = _WaterApi()..failRead = true;
    try {
      await tester.pumpWidget(page(api, f.store));
      await _pumpUntil(tester, () => tester.any(find.text('3 × 250 ml')),
          describe: 'the moved count to show');
      expect(api.imports, hasLength(1));
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('signed out, a tap right after a step counts for that day only',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'water_ml_anon_${waterDayKey(isoDateOf(DateTime.now()))}': 1000,
    });
    final f = await _store('anon_water_step_');
    try {
      await tester.pumpWidget(page(_NoConsentApi(), f.store));
      await _pumpUntil(tester, () => tester.any(find.text('4 × 250 ml')),
          describe: 'today\'s count to show');
      await tester.tap(find.byTooltip('Previous day'));
      await tester.tap(find.byTooltip('Add water'));
      await _pumpUntil(tester, () => tester.any(find.text('1 × 250 ml')),
          describe: 'the previous day\'s own first glass');
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('this phone\'s own counts move to the account, an earlier move '
      'or not',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'water_moved_u1': true,
      'water_ml_u1_2026-8-3': 750,
      'water_ml_u1_2026-12-1': 0,
      'water_ml_u1_nonsense': 500,
      'water_ml_u2_2026-8-3': 1000,
    });
    final f = await _store('server_water_move_');
    final api = _WaterApi(serverMl: 0);
    try {
      await tester.pumpWidget(page(api, f.store));
      await _pumpUntil(tester, () => api.imports.isNotEmpty,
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

      await tester.tap(find.byTooltip('Previous day'));
      await tester.pump();
      await tester.pump();
      expect(api.imports.length, 1, reason: 'nothing is left to move');
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });
}

void _livenessTests() {
  setUpAll(() => initializeDateFormatting());
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the viewed day survives a switch away from the tab',
      (tester) async {
    // NutritionScreen is a tab body of the fitness hub's TabBarView, which
    // disposes the tabs either side of the visible one. Without
    // AutomaticKeepAliveClientMixin the day the user stepped to — and the
    // whole arrival refresh — was thrown away on every return (issue #921).
    final f = await _store('keepalive_');
    try {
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
                    NutritionScreen(api: _OfflineFakeApi(), store: f.store),
                    const Center(child: Text('other tab')),
                  ]),
                ),
              ],
            ),
          ),
        ),
      ));
      await tester.pump();
      await tester.tap(find.byTooltip('Previous day'));
      await tester.pumpAndSettle();
      expect(find.text('Yesterday'), findsOneWidget);

      await tester.tap(find.text('Other'));
      await tester.pumpAndSettle();
      expect(find.text('other tab'), findsOneWidget);

      await tester.tap(find.text('Food'));
      await tester.pumpAndSettle();
      expect(find.text('Yesterday'), findsOneWidget,
          reason: 'the tab kept its state instead of re-mounting on today');
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('the day is re-derived at local midnight, not frozen at mount',
      (tester) async {
    // The screen is never torn down, so a day stored at mount held for the
    // life of the process and a log filed the next morning landed in
    // yesterday. The roll re-reads the clock and re-pulls the window.
    final f = await _store('midnight_');
    final api = _SlowFoodApi();
    try {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NutritionScreen(api: api, store: f.store),
      ));
      await tester.pump();
      expect(api.pulls, 1, reason: 'the arrival refresh');

      final toMidnight =
          Duration(milliseconds: msUntilNextLocalMidnight(DateTime.now()));
      await tester.pump(toMidnight + const Duration(seconds: 1));
      await tester.pump();
      expect(api.pulls, 2,
          reason: 'midnight re-pulls the day rather than keeping yesterday');
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('Log food without health-data consent asks first and logs nothing',
      (tester) async {
    final f = await _store('noconsent_');
    try {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NutritionScreen(api: _NoConsentApi(), store: f.store),
      ));
      await tester.pump();
      await _openLogFood(tester);
      final l10n = lookupAppLocalizations(const Locale('en'));
      expect(find.text(l10n.healthConsentFoodTitle), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, l10n.commonCancel));
      await tester.pumpAndSettle();
      expect(find.byType(NutritionLogSheet), findsNothing);
      expect(f.store.rows, isEmpty);
    } finally {
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('Log food stays live while the arrival refresh is in flight',
      (tester) async {
    // Every control in the toolbar writes through the offline-first store, so
    // gating them on a server read made the surface's only way in unavailable
    // for the length of a seven-hop refresh (issue #921).
    final f = await _store('addlive_');
    final api = _SlowFoodApi(hold: true);
    try {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // Parks the loading rows' pulse, which would never settle.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: NutritionScreen(api: api, store: f.store),
      ));
      await tester.pump();
      expect(api.pulls, 1, reason: 'the refresh is still hanging');

      await _openLogFood(tester);
      expect(find.byType(NutritionLogSheet), findsOneWidget);
    } finally {
      api.gate.complete();
      await pumpUntilStoreWritesSettle(tester);
      f.dir.deleteSync(recursive: true);
    }
  });
}
