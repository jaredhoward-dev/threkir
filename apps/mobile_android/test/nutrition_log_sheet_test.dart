import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, ListCard;

import '../lib/deleted_items.dart';
import '../lib/diary_day.dart';
import '../lib/food_composer.dart';
import '../lib/food_memory.dart';
import '../lib/food_search.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/date_format.dart';
import '../lib/local_food_store.dart';
import '../lib/offline_sync_store.dart' show AccountMark;
import '../lib/widgets/food_estimate_badge.dart';
import '../lib/widgets/nutrition_log_sheet.dart';
import 'pump_until.dart';
import 'three_button_nav_bar.dart' show kThreeButtonNavBar;
import 'worst_case_layout.dart';

/// A temp-dir-backed store plus a `persisted` probe.
///
/// `OfflineSyncStore.persist` populates the in-memory rows BEFORE its atomic
/// write, and ends with `notifyListeners()` once both the row file and the
/// index are on disk — so the notification, not the row count, is what says
/// the write is safely past the temp dir's teardown.
Future<({LocalFoodStore store, Directory dir, bool Function() persisted})>
    _store(String tag) async {
  final dir = Directory.systemTemp.createTempSync('nutrition_log_$tag');
  final store = LocalFoodStore();
  await store.init(overrideDirectory: dir);
  var persisted = false;
  store.addListener(() => persisted = true);
  return (store: store, dir: dir, persisted: () => persisted);
}

/// A store whose create throws, to drive the save-failure path.
class _ThrowingFoodStore extends LocalFoodStore {
  @override
  Future<StoredFood> createLocal({
    required AccountMark mark,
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
    String? productRef,
    bool isPublic = false,
    bool isEstimate = false,
  }) async {
    throw StateError('disk write failed');
  }
}

/// A store whose delete throws while [stuck], to drive a failed undo.
class _StuckFoodStore extends LocalFoodStore {
  bool stuck = true;

  @override
  Future<void> deleteLocal(String id,
      {DeletePromise promise = DeletePromise.none}) async {
    if (stuck) throw StateError('disk');
    await super.deleteLocal(id, promise: promise);
  }
}

Widget _host(
  LocalFoodStore store, {
  FoodFetcher? fetcher,
  BarcodeScanner? scanner,
  String? usdaApiKey,
  String? diaryDate,
}) =>
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: NutritionLogSheet(
          store: store,
          fetcher: fetcher,
          scanner: scanner,
          usdaApiKey: usdaApiKey,
          diaryDate: diaryDate,
        ),
      ),
    );

const _usdaSample = {
  'foods': [
    {
      'fdcId': 555,
      'description': 'Oats, raw',
      'foodNutrients': [
        {'nutrientNumber': '208', 'value': 379},
      ],
    },
  ],
};

const _sample = {
  'products': [
    {
      'code': '111',
      'product_name': 'Rolled Oats',
      'nutriments': {
        'energy-kcal_100g': 389,
        'proteins_100g': 16.9,
      },
    },
  ],
};

void main() {


  testWidgets('manual entry logs a food item to the store', (tester) async {
    final f = await _store('manual_');
    try {
      await tester.pumpWidget(_host(f.store));
      await tester.pump();
      await tester.tap(find.text('Enter manually'));
      await tester.pump();
      await tester.enterText(find.byType(TextField).last, ''); // focus
      // Item name is the first TextField inside the manual block; simplest is
      // to target by its label text field — fill name + calories.
      await tester.enterText(find.widgetWithText(TextField, 'Item name'), 'Banana');
      await tester.enterText(find.widgetWithText(TextField, 'Calories'), '105');
      await tester.pump();
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Add'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await pumpUntil(tester, f.persisted,
          describe: "the entry's row + index files to land on disk");
      expect(f.store.rows, hasLength(1));
      final e = f.store.rows.first;
      expect(e['item_name'], 'Banana');
      expect(e['meal_slot'], mealSlotForTime(DateTime.now()),
          reason: 'the composer opens on the slot the clock is in');
      expect(e['calories'], 105.0);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a typed item name past the limit is refused and kept',
      (tester) async {
    final f = await _store('too_long_');
    try {
      await tester.pumpWidget(_host(f.store));
      await tester.pump();
      await tester.tap(find.text('Enter manually'));
      await tester.pump();
      final long = 'b' * 201;
      await tester.enterText(
          find.widgetWithText(TextField, 'Item name'), long);
      await tester.enterText(find.widgetWithText(TextField, 'Calories'), '105');
      await tester.pump();
      final add = find.widgetWithText(FilledButton, 'Add');
      await tester.ensureVisible(add);
      await tester.pump();
      await tester.tap(add);
      await tester.pump();
      await tester.pump();
      expect(find.text('Too long: 201/200. Shorten the text to continue.'),
          findsOneWidget);
      expect(f.store.rows, isEmpty);
      expect(find.text(long, skipOffstage: false), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 1));
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a diaryDate stamps the entry inside that day, not at now',
      (tester) async {
    // The point of the /nutrition day stepper: a composer opened while
    // reviewing a past day must back-fill it, never silently log to today.
    final f = await _store('manual_backfill_');
    final now = DateTime.now();
    final past = DateTime(now.year, now.month, now.day - 3);
    final iso =
        '${past.year}-${past.month.toString().padLeft(2, '0')}-${past.day.toString().padLeft(2, '0')}';
    try {
      await tester.pumpWidget(_host(f.store, diaryDate: iso));
      await tester.pump();
      await tester.tap(find.text('Enter manually'));
      await tester.pump();
      await tester.enterText(
          find.widgetWithText(TextField, 'Item name'), 'Banana');
      await tester.enterText(find.widgetWithText(TextField, 'Calories'), '105');
      await tester.pump();
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Add'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await pumpUntil(tester, f.persisted,
          describe: "the entry's row + index files to land on disk");
      expect(f.store.rows, hasLength(1));
      final at =
          DateTime.parse(f.store.rows.first['started_at'] as String).toLocal();
      expect(at.year, past.year);
      expect(at.month, past.month);
      expect(at.day, past.day);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('manual entry persists the extended nutrients (issue #492)',
      (tester) async {
    final f = await _store('manual_ext_');
    try {
      await tester.pumpWidget(_host(f.store));
      await tester.pump();
      await tester.tap(find.text('Enter manually'));
      await tester.pump();
      await tester.enterText(find.widgetWithText(TextField, 'Item name'), 'Cereal');
      await tester.enterText(find.widgetWithText(TextField, 'Calories'), '380');
      await tester.enterText(find.widgetWithText(TextField, 'Fiber (g)'), '4');
      await tester.enterText(find.widgetWithText(TextField, 'Sodium (mg)'), '500');
      await tester.pump();
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Add'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await pumpUntil(tester, f.persisted,
          describe: "the entry's row + index files to land on disk");
      expect(f.store.rows, hasLength(1));
      final e = f.store.rows.first;
      expect(e['fiber_g'], 4.0);
      expect(e['sodium_mg'], 500.0);
      // An unfilled extended field stays null, never a phantom 0.
      expect(e['sugar_g'], isNull);
      expect(e['cholesterol_mg'], isNull);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  // Issue #1374: a search result is a ListCard.row with its source tag.
  worstCaseTestWidgets('Food search results', (tester, locale) async {
    final f = await _store('search_worst_');
    try {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Scaffold(
          body: NutritionLogSheet(
            store: f.store,
            fetcher: (u) async => jsonEncode(_sample),
          ),
        ),
      ));
      await tester.pump();
      final search = find.widgetWithText(
          TextField, l10nFor(locale).nutritionSearchHint);
      await tester.ensureVisible(search);
      await tester.enterText(search, 'oats');
      await tester.pump(const Duration(milliseconds: 400));
      await pumpUntil(tester, () => tester.any(find.text('Rolled Oats')),
          describe: 'the Open Food Facts result to render');
      await walkScrollable(
          tester, find.byType(Scrollable).first, 'Food search results');
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  // Issue #1374: two number fields per row cut "Saturated fat (g)" at 320 dp
  // and 2x; a FieldPair stacks them where a label would not fit.
  worstCaseTestWidgets('Food manual entry', (tester, locale) async {
    final f = await _store('manual_worst_');
    try {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Scaffold(body: NutritionLogSheet(store: f.store)),
      ));
      await tester.pump();
      final l10n = l10nFor(locale);
      final open = find.text(l10n.nutritionManualEntry);
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pump();
      Rect field(String label) =>
          tester.getRect(find.widgetWithText(TextField, label));
      final sat = field('${l10n.nutritionSaturatedFat} (g)');
      final sodium = field('${l10n.nutritionSodium} (mg)');
      expect(sodium.top, greaterThan(sat.bottom),
          reason: 'the pair stacks rather than halving the label');
      expect(sat.width, sodium.width);
      await walkScrollable(
          tester, find.byType(Scrollable).first, 'Food manual entry');
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('search renders Open Food Facts results via the injected fetcher',
      (tester) async {
    final f = await _store('search_');
    try {
      await tester.pumpWidget(_host(f.store, fetcher: (u) async {
        return jsonEncode(_sample);
      }));
      await tester.pump();
      await tester.enterText(
          find.widgetWithText(TextField, 'Search for a food'), 'oats');
      // Debounce (350ms) then the async search resolves.
      await tester.pump(const Duration(milliseconds: 400));
      await pumpUntil(tester, () => tester.any(find.text('Rolled Oats')),
          describe: 'the Open Food Facts result to render');
      expect(find.text('Rolled Oats'), findsOneWidget);
      expect(find.textContaining('389 kcal / 100 g'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a failed search shows a retry state, not a misleading "no matches"',
      (tester) async {
    final f = await _store('search_fail_');
    try {
      var failNext = true;
      await tester.pumpWidget(_host(f.store, fetcher: (u) async {
        if (failNext) throw const SocketException('network down');
        return '{"products": []}';
      }));
      await tester.pump();
      await tester.enterText(
          find.widgetWithText(TextField, 'Search for a food'), 'oats');
      await tester.pump(const Duration(milliseconds: 400));
      await pumpUntil(tester, () => tester.any(find.textContaining('Search failed')),
          describe: 'the search failure state to render');

      // The distinct failure copy + retry button — NOT the no-results state.
      expect(find.textContaining('Search failed'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Retry search'), findsOneWidget);
      expect(find.text('No matches. Try another term or enter it manually below.'),
          findsNothing);

      // Retry after recovery resolves to the genuine empty state.
      failNext = false;
      await tester.tap(find.widgetWithText(OutlinedButton, 'Retry search'));
      await pumpUntil(
          tester,
          () => tester.any(find.text(
              'No matches. Try another term or enter it manually below.')),
          describe: 'the retried search to resolve to the empty state');
      expect(find.textContaining('Search failed'), findsNothing);
      expect(find.text('No matches. Try another term or enter it manually below.'),
          findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a failed save surfaces an error and keeps the sheet open',
      (tester) async {
    await tester.pumpWidget(_host(_ThrowingFoodStore()));
    await tester.pump();
    await tester.tap(find.text('Enter manually'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Item name'), 'Banana');
    await tester.enterText(find.widgetWithText(TextField, 'Calories'), '105');
    await tester.pump();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Add'));
    await tester.pump();
    await tester.runAsync(
        () => tester.tap(find.widgetWithText(FilledButton, 'Add')));
    await pumpUntil(
        tester, () => tester.any(find.text("Couldn't log food. Try again.")),
        describe: 'the failure to be said');
    // Error banner shows; the sheet stays open (still find the form fields).
    expect(find.text("Couldn't log food. Try again."), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Item name'), findsOneWidget);
  });

  testWidgets('a scanned barcode that matches opens the confirm-portion dialog',
      (tester) async {
    final f = await _store('scan_match_');
    try {
      await tester.pumpWidget(_host(
        f.store,
        // The product-by-barcode lookup response shape ({status, product}).
        fetcher: (u) async => jsonEncode(const {
          'status': 1,
          'product': {
            'code': '737628064502',
            'product_name': 'Rolled Oats',
            'nutriments': {'energy-kcal_100g': 389},
          },
        }),
        scanner: (_) async => '737628064502',
      ));
      await tester.pump();
      await tester.tap(find.byTooltip('Scan barcode'));
      await pumpUntil(tester, () => tester.any(find.text('Rolled Oats')),
          describe: 'the scanned product to resolve');
      await tester.pumpAndSettle();
      // The portion dialog opened on the matched product.
      expect(find.text('Rolled Oats'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Portion (g)'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a scanned barcode with no match shows the not-found message',
      (tester) async {
    final f = await _store('scan_nomatch_');
    try {
      await tester.pumpWidget(_host(
        f.store,
        fetcher: (u) async => '{"status": 0}',
        scanner: (_) async => '000000000000',
      ));
      await tester.pump();
      await tester.tap(find.byTooltip('Scan barcode'));
      await pumpUntil(tester, () => tester.any(find.textContaining('No product found')),
          describe: 'the not-found message for an unmatched barcode');
      expect(find.textContaining('No product found'), findsOneWidget);
      // The manual / search fallback is still present.
      expect(find.text('Enter manually'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a scan lookup failure shows the distinct scan-failed message',
      (tester) async {
    final f = await _store('scan_fail_');
    try {
      await tester.pumpWidget(_host(
        f.store,
        fetcher: (u) async => throw const SocketException('network down'),
        scanner: (_) async => '737628064502',
      ));
      await tester.pump();
      await tester.tap(find.byTooltip('Scan barcode'));
      await pumpUntil(tester, () => tester.any(find.textContaining('Scan failed')),
          describe: 'the scan-failed message');
      expect(find.textContaining('Scan failed'), findsOneWidget);
      expect(find.text('Enter manually'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a cancelled scan does nothing and leaves the composer untouched',
      (tester) async {
    final f = await _store('scan_cancel_');
    try {
      await tester.pumpWidget(_host(f.store, scanner: (_) async => null));
      await tester.pump();
      await tester.tap(find.byTooltip('Scan barcode'));
      // Absence assertion, and deliberately still a fixed window: a cancelled
      // scan's only state change is `_scanning` true→false, so every rendered
      // condition here also holds before the tap. Nothing to poll for.
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      expect(find.textContaining('No product found'), findsNothing);
      expect(find.textContaining('Scan failed'), findsNothing);
      expect(f.store.rows, isEmpty);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a picked product is kept on the entry as its product reference',
      (tester) async {
    final f = await _store('product_');
    try {
      await tester.pumpWidget(
          _host(f.store, fetcher: (u) async => jsonEncode(_sample)));
      await tester.pump();
      await tester.enterText(
          find.widgetWithText(TextField, 'Search for a food'), 'oats');
      await tester.pump(const Duration(milliseconds: 400));
      await pumpUntil(tester, () => tester.any(find.text('Rolled Oats')),
          describe: 'the result to render');
      await tester.tap(find.text('Rolled Oats'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
      await pumpUntil(tester, f.persisted, describe: 'the entry to persist');
      expect(f.store.rows.single['product_ref'], 'off:111');
      expect(f.store.rows.single['external_id'], isNull);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('with a USDA key set, results are labelled by source (OFF + USDA)',
      (tester) async {
    final f = await _store('source_');
    try {
      await tester.pumpWidget(_host(
        f.store,
        usdaApiKey: 'SECRET',
        fetcher: (u) async => u.toString().contains('usda')
            ? jsonEncode(_usdaSample)
            : jsonEncode(_sample),
      ));
      await tester.pump();
      await tester.enterText(
          find.widgetWithText(TextField, 'Search for a food'), 'oats');
      await tester.pump(const Duration(milliseconds: 400));
      await pumpUntil(tester, () => tester.any(find.text('Oats, raw')),
          describe: 'both source-labelled results to render');
      expect(find.text('Rolled Oats'), findsOneWidget);
      expect(find.text('Oats, raw'), findsOneWidget);
      expect(find.text('Open Food Facts'), findsOneWidget);
      expect(find.text('USDA'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  group('adding several foods', () {
    const porridge = FoodEntry(
        id: 'r1', itemName: 'Porridge', calories: 390, proteinG: 12,
        fiberG: 6, productRef: 'off:9', isEstimate: true);
    const flatWhite =
        FoodEntry(id: 'r2', itemName: 'Flat white', calories: 120);
    final l10n = lookupAppLocalizations(const Locale('en'));

    late LocalFoodStore store;
    late Directory disk;
    late List<bool?> results;

    Future<void> open(
      WidgetTester tester, {
      String? initialSlot = 'dinner',
      String? diaryDate,
      List<FoodEntry> Function(String)? recentFor,
      List<SavedFoodOption> Function(LocalFoodStore)? saved,
      ValueListenable<List<SavedFoodOption>>? savedSource,
      LocalFoodStore? use,
      ThemeData? theme,
    }) async {
      final f = await _store('several_');
      disk = f.dir;
      if (use != null) await use.init(overrideDirectory: f.dir);
      store = use ?? f.store;
      settleWritesAfterTest(store.debugWritesSettled);
      results = [];
      addTearDown(() {
        if (f.dir.existsSync()) f.dir.deleteSync(recursive: true);
      });
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => results.add(await showNutritionLogSheet(
              context: context,
              store: store,
              initialSlot: initialSlot,
              diaryDate: diaryDate,
              recentFor: recentFor ?? (_) => const [porridge, flatWhite],
              saved: saved?.call(store) ?? const [],
              savedSource: savedSource,
            )),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> pastDoubleTap(WidgetTester tester) =>
        tester.pump(kDoubleTapTimeout + const Duration(milliseconds: 1));

    Future<void> tapAndAdd(
        WidgetTester tester, Finder target, int total) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await pumpUntil(
          tester, () => tester.any(find.text(l10n.nutritionAddedCount(total))),
          describe: 'the running count to reach $total');
      await pastDoubleTap(tester);
    }

    storeWidgetTest('one tap adds a recent food to the meal, as it was',
        (tester) async {
      await open(tester);
      expect(find.text('Add food to Dinner'), findsWidgets);
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      await tapAndAdd(tester, find.text('Porridge'), 1);
      final row = store.rows.single;
      expect(row['meal_slot'], 'dinner');
      expect(row['calories'], 390.0);
      expect(row['fiber_g'], 6.0);
      expect(row['product_ref'], 'off:9');
      expect(row['is_estimate'], isTrue);
      expect(find.text('Porridge added'), findsOneWidget);

      await tapAndAdd(tester, find.text('Flat white'), 2);
      expect(find.text('2 foods added'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await tester.pumpAndSettle();
      expect(find.byType(NutritionLogSheet), findsNothing);
      expect(results, [true]);
    });

    storeWidgetTest('the close button and system Back also report the add',
        (tester) async {
      for (final leave in <Future<void> Function()>[
        () => tester.tap(find.byType(CloseButton)),
        () => tester.binding.handlePopRoute(),
      ]) {
        await open(tester);
        await tapAndAdd(tester, find.text('Porridge'), 1);
        await leave();
        await tester.pumpAndSettle();
        expect(find.byType(NutritionLogSheet), findsNothing);
        expect(results, [true]);
      }
    });

    storeWidgetTest('closing with nothing added reports nothing', (tester) async {
      await open(tester);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(results, [null]);
    });

    storeWidgetTest('Undo removes the last food only', (tester) async {
      await open(tester);
      await tapAndAdd(tester, find.text('Porridge'), 1);
      await tapAndAdd(tester, find.text('Flat white'), 2);
      await tester.tap(find.widgetWithText(TextButton, 'Undo'));
      await pumpUntil(
          tester, () => tester.any(find.text('Flat white removed')),
          describe: 'the undo to land');
      expect(store.rows.single['item_name'], 'Porridge');
      expect(find.text('1 food added'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Undo'), findsNothing);
    });

    storeWidgetTest('a double tap adds a food once', (tester) async {
      await open(tester);
      await tester.tap(find.text('Porridge'));
      await tester.tap(find.text('Porridge'), warnIfMissed: false);
      await pumpUntil(tester, () => tester.any(find.text('1 food added')),
          describe: 'the add to land');
      // The save is over by now, so only the settling window drops this one.
      await tester.tap(find.text('Porridge'));
      await tester.pump();
      expect(store.rows, hasLength(1));
      await tester.tap(find.widgetWithText(FilledButton, 'Done'));
      await tester.pumpAndSettle();
      expect(find.byType(NutritionLogSheet), findsOneWidget,
          reason: 'Done takes the place of Add, under the same finger');
      await pastDoubleTap(tester);
      await tapAndAdd(tester, find.text('Porridge'), 2);
      expect(store.rows, hasLength(2));
    });

    storeWidgetTest('a manual add clears its fields, so leaving asks nothing',
        (tester) async {
      await open(tester);
      await tester.ensureVisible(find.text('Enter manually'));
      await tester.tap(find.text('Enter manually'));
      await tester.pump();
      await tester.enterText(
          find.widgetWithText(TextField, 'Item name'), 'Banana');
      await tester.pump();
      await tapAndAdd(tester, find.widgetWithText(FilledButton, 'Add'), 1);
      expect(find.widgetWithText(TextField, 'Item name'), findsNothing);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(results, [true]);
    });

    storeWidgetTest('typed manual fields still ask before leaving, after an add',
        (tester) async {
      await open(tester);
      await tapAndAdd(tester, find.text('Porridge'), 1);
      await tester.ensureVisible(find.text('Enter manually'));
      await tester.tap(find.text('Enter manually'));
      await tester.pump();
      await tester.enterText(
          find.widgetWithText(TextField, 'Item name'), 'Banana');
      await tester.pump();
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text(l10n.discardChangesDiscard));
      await tester.pumpAndSettle();
      expect(results, [true]);
    });

    storeWidgetTest('a food added to a past day lands on that day', (tester) async {
      final now = DateTime.now();
      final past = DateTime(now.year, now.month, now.day - 3);
      await open(tester, diaryDate: past.toIso8601String().substring(0, 10));
      await tapAndAdd(tester, find.text('Porridge'), 1);
      final at =
          DateTime.parse(store.rows.single['started_at'] as String).toLocal();
      expect(DateTime(at.year, at.month, at.day), past);
    });

    storeWidgetTest('without a meal the recent foods follow the one picked',
        (tester) async {
      await open(tester,
          initialSlot: null,
          recentFor: (slot) => [
                FoodEntry(id: slot, itemName: 'Usual $slot'),
              ]);
      expect(find.text('Log food'), findsWidgets);
      final preset = mealSlotForTime(DateTime.now());
      final other = preset == 'lunch' ? 'dinner' : 'lunch';
      expect(find.text('Usual $preset'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester
          .tap(find.text(other == 'lunch' ? 'Lunch' : 'Dinner').last);
      await tester.pumpAndSettle();
      expect(find.text('Usual $preset'), findsNothing);
      await tapAndAdd(tester, find.text('Usual $other'), 1);
      expect(store.rows.single['meal_slot'], other);
    });

    storeWidgetTest('a saved meal says and keeps its own meal until one is picked',
        (tester) async {
      final slots = <String?>[];
      await open(tester,
          initialSlot: null,
          recentFor: (_) => const [],
          saved: (s) => [
                SavedFoodOption(
                  name: 'Burrito bowl',
                  detail: '2 items',
                  isRecipe: false,
                  savedSlots: const ['breakfast', 'snack'],
                  onLog: (slot, at) async {
                    slots.add(slot);
                    await s.createLocal(mark: s.accountMark(), startedAt: at, itemName: 'Rice');
                    return true;
                  },
                ),
              ]);
      expect(find.text('Breakfast, Snack · 2 items'), findsOneWidget);
      expect(
          find.byTooltip(
              l10n.nutritionAddUsual('Burrito bowl', 'Breakfast, Snack')),
          findsOneWidget);
      await tapAndAdd(tester, find.text('Burrito bowl'), 1);

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dinner').last);
      await tester.pumpAndSettle();
      expect(find.text('2 items'), findsOneWidget);
      expect(find.byTooltip(l10n.nutritionAddUsual('Burrito bowl', 'Dinner')),
          findsOneWidget);
      await tapAndAdd(tester, find.text('Burrito bowl'), 2);
      expect(slots, [null, 'dinner']);
    });

    storeWidgetTest('a form opened on a meal sends a saved meal there',
        (tester) async {
      final slots = <String?>[];
      await open(tester, saved: (s) => [
            SavedFoodOption(
              name: 'Burrito bowl',
              detail: '2 items',
              isRecipe: false,
              savedSlots: const ['breakfast'],
              onLog: (slot, at) async {
                slots.add(slot);
                await s.createLocal(mark: s.accountMark(), startedAt: at, itemName: 'Rice');
                return true;
              },
            ),
          ]);
      expect(find.text('2 items'), findsOneWidget);
      await tapAndAdd(tester, find.text('Burrito bowl'), 1);
      expect(slots, ['dinner']);
    });

    Future<void> writeTwo(LocalFoodStore s, String? slot, DateTime at) async {
      for (final name in ['Rice', 'Beans']) {
        await s.createLocal(mark: s.accountMark(), startedAt: at, itemName: name, mealSlot: slot);
      }
    }

    storeWidgetTest('Undo takes back every food of a saved meal', (tester) async {
      await open(tester, saved: (s) => [
            SavedFoodOption(
              name: 'Burrito bowl',
              detail: '2 items',
              kcal: 640,
              isRecipe: false,
              onLog: (slot, at) async {
                await writeTwo(s, slot, at);
                return true;
              },
            ),
          ]);
      expect(find.text('2 items · 640 kcal'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Eaten recently')).dy,
          lessThan(tester.getTopLeft(find.text('Saved meals and recipes')).dy));
      await tapAndAdd(tester, find.text('Burrito bowl'), 2);
      expect(store.rows.map((r) => r['meal_slot']).toSet(), {'dinner'});
      await tester.tap(find.widgetWithText(TextButton, 'Undo'));
      await pumpUntil(
          tester, () => tester.any(find.text('Burrito bowl removed')),
          describe: 'the undo to land');
      expect(store.rows, isEmpty);
    });

    storeWidgetTest('a saved meal that fails partway leaves nothing behind',
        (tester) async {
      await open(tester, saved: (s) => [
            SavedFoodOption(
              name: 'Burrito bowl',
              detail: '2 items',
              isRecipe: false,
              onLog: (slot, at) async {
                await writeTwo(s, slot, at);
                return false;
              },
            ),
          ]);
      await tester.ensureVisible(find.text('Burrito bowl'));
      await tester.tap(find.text('Burrito bowl'));
      await pumpUntil(
          tester, () => tester.any(find.text(l10n.nutritionSaveFailed)),
          describe: 'the failure to be said');
      expect(store.rows, isEmpty);
      expect(find.widgetWithText(FilledButton, 'Done'), findsNothing);
    });

    storeWidgetTest('deleting a saved recipe asks first, and comes back if it fails',
        (tester) async {
      var fail = true;
      var deletes = 0;
      await open(tester, saved: (_) => [
            SavedFoodOption(
              name: 'Chilli',
              detail: '4 servings',
              isRecipe: true,
              onLog: (_, __) async => true,
              onDelete: (_) async {
                deletes++;
                if (fail) throw StateError('disk');
              },
            ),
          ]);
      final delete = find.byTooltip('Remove Chilli');
      Future<void> tapDelete(String answer) async {
        await tester.ensureVisible(delete);
        await tester.tap(delete);
        await tester.pumpAndSettle();
        expect(find.text(l10n.nutritionDeleteRecipeTitle), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, answer));
        await tester.pumpAndSettle();
      }

      await tapDelete(l10n.commonCancel);
      expect(deletes, 0);
      tester.takeAnnouncements();
      await tapDelete(l10n.nutritionDeleteRecipe);
      expect(tester.takeAnnouncements().single.message,
          contains('Couldn’t delete the recipe'));
      expect(deletes, 1);
      expect(find.text('Chilli'), findsOneWidget);
      expect(find.textContaining('Couldn’t delete the recipe'), findsOneWidget);
      fail = false;
      await tapDelete(l10n.nutritionDeleteRecipe);
      expect(find.text('Chilli'), findsNothing);
      expect(find.text(l10n.nutritionSavedHeading), findsNothing);
    });

    storeWidgetTest('a saved meal the trash will keep is deleted with both '
        'outcomes offered', (tester) async {
      final promises = <DeletePromise>[];
      var kept = true;
      await open(tester, saved: (_) => [
            for (final name in ['Usual', 'Other', 'Third'])
              SavedFoodOption(
                name: name,
                detail: '2 foods',
                isRecipe: false,
                onLog: (_, __) async => true,
                onDelete: (p) async => promises.add(p),
                canRestore: () => kept,
              ),
          ]);
      Future<void> delete(String name, String answer) async {
        final button = find.byTooltip('Remove $name');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.text(l10n.nutritionDeleteTemplateTitle), findsOneWidget);
        await tester.tap(find.widgetWithText(TextButton, answer));
        await tester.pumpAndSettle();
      }

      await tester.ensureVisible(find.byTooltip('Remove Usual'));
      await tester.tap(find.byTooltip('Remove Usual'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.recentlyDeletedChoice), findsOneWidget);
      expect(find.text(l10n.nutritionDeleteTemplateMessage('Usual')),
          findsNothing);
      await tester.tap(find.widgetWithText(TextButton, l10n.commonCancel));
      await tester.pumpAndSettle();
      expect(promises, isEmpty);

      await delete('Usual', l10n.nutritionDeleteTemplate);
      await delete('Other', l10n.recentlyDeletedForGood);
      kept = false;
      await tester.ensureVisible(find.byTooltip('Remove Third'));
      await tester.tap(find.byTooltip('Remove Third'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.recentlyDeletedChoice), findsNothing);
      expect(find.text(l10n.recentlyDeletedForGood), findsNothing);
      await tester.tap(
          find.widgetWithText(TextButton, l10n.nutritionDeleteTemplate));
      await tester.pumpAndSettle();
      expect(promises, [
        DeletePromise.restorable,
        DeletePromise.forGood,
        DeletePromise.none,
      ]);
      expect(find.text('Usual'), findsNothing);
    });

    storeWidgetTest('a form that follows its stores shows a restored meal at '
        'once, one deleted here included', (tester) async {
      final source = ValueNotifier<List<SavedFoodOption>>(const []);
      addTearDown(source.dispose);
      SavedFoodOption meal(String id, String name) => SavedFoodOption(
            id: id,
            name: name,
            detail: '2 foods',
            isRecipe: false,
            onLog: (_, __) async => true,
            onDelete: (_) async => source.value = [
              for (final o in source.value)
                if (o.id != id) o,
            ],
          );
      source.value = [meal('a', 'Usual'), meal('b', 'Other')];
      await open(tester, savedSource: source);
      expect(find.text('Usual'), findsOneWidget);

      await tester.ensureVisible(find.byTooltip('Remove Usual'));
      await tester.tap(find.byTooltip('Remove Usual'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(l10n.nutritionDeleteTemplate)));
      await tester.pumpAndSettle();
      expect(find.text('Usual'), findsNothing);
      expect(find.text('Other'), findsOneWidget);

      // Restored from Recently deleted: the store is told, and builds the
      // options again under the same id.
      source.value = [meal('a', 'Usual'), ...source.value];
      await tester.pump();
      expect(find.text('Usual'), findsOneWidget);

      source.value = [...source.value, meal('c', 'Race breakfast')];
      await tester.pump();
      expect(find.text('Race breakfast'), findsOneWidget);
    });

    storeWidgetTest('a deleted saved food is said, and focus goes to the next row, '
        'else the search box', (tester) async {
      final handle = tester.ensureSemantics();
      final moved = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      await open(tester, saved: (_) => [
            for (final name in ['Oats', 'Chilli', 'Curry'])
              SavedFoodOption(
                name: name,
                detail: '4 servings',
                isRecipe: true,
                onLog: (_, __) async => true,
                onDelete: (_) async {},
              ),
          ]);
      messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, (m) async {
        if (m is Map && m['type'] == 'focus') moved.add(m['nodeId']);
        if (m is Map && m['type'] == 'announce') {
          moved.add((m['data'] as Map)['message']);
        }
        return null;
      });
      addTearDown(() => messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, null));
      Future<void> delete(String name) async {
        moved.clear();
        final button = find.byTooltip('Remove $name');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        await tester
            .tap(find.widgetWithText(TextButton, l10n.nutritionDeleteRecipe));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Remove $name'), findsNothing);
      }

      final box = find.descendant(
          of: find.widgetWithText(TextField, l10n.nutritionSearchHint),
          matching: find.byType(EditableText));
      await delete('Oats');
      expect(moved,
          ['Oats removed', tester.getSemantics(find.text('Chilli')).id]);
      await delete('Curry');
      expect(moved, ['Curry removed', tester.getSemantics(box).id],
          reason: 'no saved row is left below it');

      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic);
      await delete('Chilli');
      expect(tester.widget<EditableText>(box).focusNode.hasFocus, isTrue,
          reason: 'a hardware keyboard is in use');
      handle.dispose();
    });

    storeWidgetTest('a long name is whole at large text, two lines otherwise',
        (tester) async {
      useWorstCasePhone(tester);
      final f = await _store('names_');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      const names = [
        'Greek yoghurt with honey and walnuts',
        'Chicken burrito bowl with beans',
        'Porridge with banana and peanut butter',
      ];
      final sheet = NutritionLogSheet(
        store: f.store,
        initialSlot: 'lunch',
        recentFor: (_) => [
          FoodEntry(id: 'a', itemName: names[0], calories: 320),
          FoodEntry(id: 'b', itemName: names[2], isEstimate: true),
        ],
        saved: [
          SavedFoodOption(
            name: names[1],
            detail: '5 items',
            isRecipe: false,
            onLog: (_, __) async => true,
            onDelete: (_) async {},
          ),
        ],
      );
      Iterable<int> limits() => [
            for (final row in tester.widgetList<ListCard>(find.byType(ListCard)))
              row.titleMaxLines,
          ];
      await tester
          .pumpWidget(worstCaseApp(locale: const Locale('en'), home: sheet));
      await tester.pump();
      for (final name in names.take(2)) {
        expect(
            tester
                .renderObject<RenderParagraph>(find.text(name))
                .didExceedMaxLines,
            isFalse,
            reason: name);
      }
      expect(limits(), hasLength(3));
      expect(limits(), everyElement(greaterThan(5)));
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: sheet,
      ));
      await tester.pump();
      expect(limits(), [2, 2, 2]);
    });

    storeWidgetTest('a failed add says so and keeps the form', (tester) async {
      await open(tester, use: _ThrowingFoodStore());
      await tester.tap(find.text('Porridge'));
      await tester.pumpAndSettle();
      expect(find.text(l10n.nutritionSaveFailed), findsOneWidget);
      expect(find.text('Porridge'), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(results, [null]);
    });

    storeWidgetTest('a food the disk refused is not left in the diary',
        (tester) async {
      await open(tester);
      disk.deleteSync(recursive: true);
      await tester.tap(find.text('Porridge'));
      await pumpUntil(
          tester, () => tester.any(find.text(l10n.nutritionSaveFailed)),
          describe: 'the failure to be said');
      expect(store.rowsById, isEmpty);
    });

    storeWidgetTest('typing swaps the lists for results, and an add brings them back',
        (tester) async {
      final f = await _store('swap_');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NutritionLogSheet(
          store: f.store,
          initialSlot: 'lunch',
          recentFor: (_) => const [porridge],
          fetcher: (_) async => jsonEncode(_sample),
        ),
      ));
      final search = find.widgetWithText(TextField, 'Search for a food');
      await tester.enterText(search, 'oats');
      await tester.pump();
      expect(find.text('Porridge'), findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
      await pumpUntil(tester, () => tester.any(find.text('Rolled Oats')),
          describe: 'the result to render');
      await tester.tap(find.text('Rolled Oats'));
      await tester.pumpAndSettle();
      final portion = find.widgetWithText(TextField, 'Portion (g)');
      expect(tester.widget<TextField>(portion).controller!.selection,
          const TextSelection(baseOffset: 0, extentOffset: 3),
          reason: 'typing an amount replaces the 100');
      await tester.enterText(portion, '50');
      await tester.pump();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
      await pumpUntil(
          tester, () => tester.any(find.text('Rolled Oats added')),
          describe: 'the add to land');
      await tester.pumpAndSettle();
      expect(f.store.rows.single['meal_slot'], 'lunch');
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      expect(find.text('Porridge'), findsOneWidget);
    });

    storeWidgetTest('a search that lands after the box was cleared is dropped',
        (tester) async {
      final reply = Completer<String>();
      final f = await _store('late_');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      await tester.pumpWidget(_host(f.store, fetcher: (_) => reply.future));
      final search = find.widgetWithText(TextField, 'Search for a food');
      await tester.enterText(search, 'oats');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(search, '');
      await tester.pump(const Duration(milliseconds: 400));
      reply.complete(jsonEncode(_sample));
      await tester.pumpAndSettle();
      await tester.enterText(search, 'b');
      await tester.pump();
      expect(find.text('Rolled Oats'), findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
    });

    storeWidgetTest('a row is one named button in the dark theme too',
        (tester) async {
      final handle = tester.ensureSemantics();
      final f = await _store('names_');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NutritionLogSheet(
          store: f.store,
          initialSlot: 'dinner',
          recentFor: (_) => const [porridge],
        ),
      ));
      expect(
          tester.getSemantics(find.text('Porridge')),
          isSemantics(
            label: 'Porridge\nThe amounts for this food are an estimate\n390 kcal',
            hint: 'Add Porridge to Dinner',
            isButton: true,
            hasTapAction: true,
          ));
      expect(find.bySemanticsLabel('Add Porridge to Dinner'), findsNothing);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      handle.dispose();
    });

    Future<void> search(WidgetTester tester, String text) async {
      await tester.enterText(
          find.widgetWithText(TextField, l10n.nutritionSearchHint), text);
      await tester.pump();
    }

    List<String> said(WidgetTester tester) =>
        [for (final a in tester.takeAnnouncements()) a.message];

    Future<LocalFoodStore> pumpForm(
      WidgetTester tester, {
      FoodFetcher? fetcher,
      BarcodeScanner? scanner,
      List<String> logged = const [],
      List<FoodEntry> recent = const [],
      ThemeData? theme,
    }) async {
      final f = await _store('form_');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      await tester.runAsync(() async {
        for (final name in logged) {
          await f.store.createLocal(
              mark: f.store.accountMark(),
              startedAt: DateTime.now(), itemName: name, mealSlot: 'lunch');
        }
      });
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NutritionLogSheet(
          store: f.store,
          initialSlot: 'lunch',
          recentFor: (_) => recent,
          fetcher: fetcher,
          scanner: scanner,
        ),
      ));
      await tester.pump();
      return f.store;
    }

    storeWidgetTest('adding another way keeps a half-typed manual entry',
        (tester) async {
      await open(tester);
      await tester.ensureVisible(find.text('Enter manually'));
      await tester.tap(find.text('Enter manually'));
      await tester.pump();
      final name = find.widgetWithText(TextField, 'Item name');
      await tester.enterText(name, 'Banana');
      await tapAndAdd(tester, find.text('Porridge'), 1);
      expect(tester.widget<TextField>(name).controller!.text, 'Banana');
    });

    storeWidgetTest('after a failed add, Undo no longer offers the food before it',
        (tester) async {
      await open(tester);
      await tapAndAdd(tester, find.text('Porridge'), 1);
      disk.deleteSync(recursive: true);
      await tester.tap(find.text('Flat white'));
      await pumpUntil(
          tester, () => tester.any(find.text(l10n.nutritionSaveFailed)),
          describe: 'the failure to be said');
      expect(find.widgetWithText(TextButton, 'Undo'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Done'), findsOneWidget);
      expect(store.rows.single['item_name'], 'Porridge');
      expect(said(tester), ['Porridge added', l10n.nutritionSaveFailed]);
    });

    storeWidgetTest('Undo covers what a failed meal could not take back',
        (tester) async {
      final stuck = _StuckFoodStore();
      await open(tester, use: stuck, saved: (s) => [
            SavedFoodOption(
              name: 'Burrito bowl',
              detail: '2 items',
              isRecipe: false,
              onLog: (slot, at) async {
                await writeTwo(s, slot, at);
                return false;
              },
            ),
          ]);
      await tapAndAdd(tester, find.text('Porridge'), 1);
      await tester.ensureVisible(find.text('Burrito bowl'));
      await tester.tap(find.text('Burrito bowl'));
      await pumpUntil(
          tester, () => tester.any(find.text(l10n.nutritionSaveFailed)),
          describe: 'the failure to be said');
      expect(find.text('3 foods added'), findsOneWidget);
      await pastDoubleTap(tester);

      final undo = find.widgetWithText(TextButton, 'Undo');
      await tester.tap(undo);
      await pumpUntil(
          tester,
          () => tester.any(find.textContaining('Couldn’t delete the entry')),
          describe: 'the failed undo to be said');
      expect(said(tester).last, contains('Couldn’t delete the entry'));
      expect(find.text('3 foods added'), findsOneWidget);
      await pastDoubleTap(tester);

      stuck.stuck = false;
      await tester.tap(undo);
      await pumpUntil(
          tester, () => tester.any(find.text('Burrito bowl removed')),
          describe: 'the undo to land');
      expect(said(tester), ['Burrito bowl removed']);
      expect(stuck.rows.single['item_name'], 'Porridge');
    });

    storeWidgetTest('quick taps down the list each add their food once',
        (tester) async {
      await open(tester);
      final porridge = find.text('Porridge');
      final coffee = find.text('Flat white');
      await tester.tap(porridge);
      await tester.tap(coffee);
      await tester.tap(porridge);
      await pumpUntil(tester, () => tester.any(find.text('2 foods added')),
          describe: 'both adds to land');
      await tester.tap(coffee);
      await tester.pump();
      expect(store.rows.map((r) => r['item_name']),
          unorderedEquals(['Porridge', 'Flat white']));
      await pastDoubleTap(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Undo'));
      await pumpUntil(
          tester, () => tester.any(find.text('Flat white removed')),
          describe: 'the undo to land');
      expect(store.rows.single['item_name'], 'Porridge');
    });

    storeWidgetTest('the form cannot be closed while an add is being saved',
        (tester) async {
      final gate = Completer<bool>();
      await open(tester, saved: (_) => [
            SavedFoodOption(
              name: 'Burrito bowl',
              detail: '2 items',
              isRecipe: false,
              onLog: (_, __) => gate.future,
            ),
          ]);
      await tester.ensureVisible(find.text('Burrito bowl'));
      await tester.tap(find.text('Burrito bowl'));
      await tester.pump();
      await tester.tap(find.byType(CloseButton));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(NutritionLogSheet), findsOneWidget);
      gate.complete(true);
      await tester.pump();
      await pastDoubleTap(tester);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(find.byType(NutritionLogSheet), findsNothing);
    });

    storeWidgetTest('signing out closes the form, with nothing left to save',
        (tester) async {
      await open(tester);
      await tester.ensureVisible(find.text('Enter manually'));
      await tester.tap(find.text('Enter manually'));
      await tester.pump();
      await tester.enterText(
          find.widgetWithText(TextField, 'Item name'), 'Banana');
      await tester.runAsync(store.clear);
      await tester.pumpAndSettle();
      expect(find.byType(NutritionLogSheet), findsNothing);
      expect(store.rowsById, isEmpty);
    });

    storeWidgetTest('a food being saved at sign-out is not left for the next account',
        (tester) async {
      final gate = Completer<void>();
      var written = false;
      await open(tester, saved: (s) => [
            SavedFoodOption(
              name: 'Burrito bowl',
              detail: '2 items',
              isRecipe: false,
              onLog: (slot, at) async {
                await gate.future;
                await writeTwo(s, slot, at);
                written = true;
                return true;
              },
            ),
          ]);
      await tester.ensureVisible(find.text('Burrito bowl'));
      await tester.tap(find.text('Burrito bowl'));
      await tester.tap(find.text('Porridge'), warnIfMissed: false);
      await tester.pump();
      await tester.runAsync(store.clear);
      // Let the form finish closing. pumpUntil never advances the animation,
      // and the real loop draws the half-closed form again at about 0.6 s a
      // frame, which used up its whole wait on a slow machine.
      await tester.pumpAndSettle();
      expect(find.byType(NutritionLogSheet), findsNothing);
      gate.complete();
      await pumpUntil(tester, () => written, describe: 'the late write');
      await pumpUntil(tester, () => store.rowsById.isEmpty,
          describe: 'the late foods to be taken back');
      var settled = false;
      unawaited(store.debugWritesSettled().then((_) => settled = true));
      await pumpUntil(tester, () => settled, describe: 'the disk to settle');
      expect(store.rowsById, isEmpty, reason: 'Porridge was still queued');
    });

    storeWidgetTest('five recent foods, then saved meals, then the other recents',
        (tester) async {
      await open(tester,
          recentFor: (_) => [
                for (var i = 1; i <= 7; i++)
                  FoodEntry(id: '$i', itemName: 'Food $i'),
              ],
          saved: (_) => [
                SavedFoodOption(
                    name: 'Burrito bowl',
                    detail: '2 items',
                    isRecipe: false,
                    onLog: (_, __) async => true),
              ]);
      double y(String t) => tester.getTopLeft(find.text(t)).dy;
      expect(y('Food 5'), lessThan(y(l10n.nutritionSavedHeading)));
      expect(y('Burrito bowl'), lessThan(y('More foods eaten recently')));
      expect(y('More foods eaten recently'), lessThan(y('Food 6')));
    });

    storeWidgetTest('only a recent food that is an estimate is marked so',
        (tester) async {
      await open(tester);
      expect(find.byType(FoodEstimateBadge), findsOneWidget);
    });

    storeWidgetTest('recents are read once per meal and hold their order',
        (tester) async {
      final reads = <String>[];
      late LocalFoodStore s;
      s = LocalFoodStore();
      final seeded = Directory.systemTemp.createTempSync('recents_');
      addTearDown(() => seeded.deleteSync(recursive: true));
      await tester.runAsync(() async {
        await s.init(overrideDirectory: seeded);
        for (final (i, name) in ['Soup', 'Toast', 'Apple'].indexed) {
          await s.createLocal(
              mark: s.accountMark(),
              startedAt: DateTime.now().subtract(Duration(days: i + 1)),
              itemName: name,
              mealSlot: 'dinner');
        }
      });
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: NutritionLogSheet(
          store: s,
          initialSlot: 'dinner',
          recentFor: (slot) {
            reads.add(slot);
            return recentFoods(s.rows.map(FoodEntry.fromRow), slot: slot);
          },
        ),
      ));
      double y(String t) => tester.getTopLeft(find.text(t)).dy;
      expect(y('Soup'), lessThan(y('Apple')));
      await tapAndAdd(tester, find.text('Apple'), 1);
      expect(recentFoods(s.rows.map(FoodEntry.fromRow), slot: 'dinner')
          .first
          .itemName, 'Apple');
      expect(y('Soup'), lessThan(y('Apple')));
      expect(reads, ['dinner']);
    });

    storeWidgetTest('a past day is named under a meal\'s own title',
        (tester) async {
      final now = DateTime.now();
      final past = DateTime(now.year, now.month, now.day - 3);
      await open(tester, diaryDate: isoDateOf(past));
      expect(find.text(formatDateMed(past, 'en')), findsOneWidget);
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      await open(tester, diaryDate: isoDateOf(now));
      expect(find.text(formatDateMed(now, 'en')), findsNothing);
    });

    storeWidgetTest('deleting a saved meal names it a meal, and a failure is said',
        (tester) async {
      var fail = true;
      await open(tester, saved: (_) => [
            SavedFoodOption(
              name: 'Burrito bowl',
              detail: '2 items',
              isRecipe: false,
              onLog: (_, __) async => true,
              onDelete: (_) async {
                if (fail) throw StateError('disk');
              },
            ),
          ]);
      Future<void> delete() async {
        final button = find.byTooltip('Remove Burrito bowl');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(find.text(l10n.nutritionDeleteTemplateTitle), findsOneWidget);
        await tester
            .tap(find.widgetWithText(TextButton, l10n.nutritionDeleteTemplate));
        await tester.pumpAndSettle();
      }

      await delete();
      expect(find.text('Burrito bowl'), findsOneWidget);
      expect(said(tester).single, contains("Couldn't delete the saved meal"));
      fail = false;
      await delete();
      expect(find.text('Burrito bowl'), findsNothing);
    });

    storeWidgetTest('a stalled search gives up, with the log\'s own foods still there',
        (tester) async {
      final store = await pumpForm(tester,
          logged: ['Crème brûlée', 'Toast'],
          fetcher: (_) => Completer<String>().future);
      await search(tester, 'creme');
      expect(find.text('Crème brûlée'), findsOneWidget,
          reason: 'before any lookup has started');
      expect(find.text('Toast'), findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Searching…'), findsOneWidget);
      await tester.pump(foodLookupLimit);
      await tester.pump();
      expect(find.widgetWithText(OutlinedButton, 'Retry search'),
          findsOneWidget);
      expect(find.text('Crème brûlée'), findsOneWidget);
      expect(said(tester), ['Searching…', l10n.nutritionSearchFailed]);
      await tapAndAdd(tester, find.text('Crème brûlée'), 1);
      expect(store.rows, hasLength(3));
    });

    storeWidgetTest('the log\'s own foods come above the online ones',
        (tester) async {
      await pumpForm(tester,
          logged: ['Oat biscuit'], fetcher: (_) async => jsonEncode(_sample));
      await search(tester, 'oat');
      await tester.pump(const Duration(milliseconds: 400));
      await pumpUntil(tester, () => tester.any(find.text('Rolled Oats')),
          describe: 'the result to render');
      expect(tester.getTopLeft(find.text('Oat biscuit')).dy,
          lessThan(tester.getTopLeft(find.text('Rolled Oats')).dy));
      expect(said(tester), ['Searching…', '2 foods found']);
    });

    storeWidgetTest('an answer to an older search never replaces a newer one',
        (tester) async {
      final replies = <Completer<String>>[];
      await pumpForm(tester, fetcher: (_) {
        replies.add(Completer<String>());
        return replies.last.future;
      });
      String named(String name) => jsonEncode({
            'products': [
              {
                'code': name,
                'product_name': name,
                'nutriments': {'energy-kcal_100g': 1},
              },
            ],
          });
      for (final q in ['oats', 'rice', 'oats']) {
        await search(tester, q);
        await tester.pump(const Duration(milliseconds: 400));
      }
      replies[2].complete(named('newest'));
      await tester.pumpAndSettle();
      replies[0].complete(named('oldest'));
      replies[1].complete(named('older'));
      await tester.pumpAndSettle();
      expect(find.text('newest'), findsOneWidget);
    });

    storeWidgetTest('a search with no match says so aloud', (tester) async {
      await pumpForm(tester, fetcher: (_) async => '{"products": []}');
      await search(tester, 'oats');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(said(tester), ['Searching…', l10n.nutritionNoResults]);
    });

    storeWidgetTest('every end of a barcode lookup is said aloud', (tester) async {
      var reply = () => Future.value('{"status": 0}');
      await pumpForm(tester,
          fetcher: (_) => reply(), scanner: (_) async => '737628064502');
      Future<void> scan() async {
        await tester.tap(find.byTooltip('Scan barcode'));
        await tester.pump();
        await tester.pump();
      }

      await scan();
      await tester.pump(foodLookupLimit);
      expect(said(tester), ['Looking up…', l10n.nutritionScanNotFound]);
      reply = () => Completer<String>().future;
      await scan();
      await tester.pump(foodLookupLimit);
      await tester.pump();
      expect(said(tester), ['Looking up…', l10n.nutritionScanFailed]);
      expect(find.text(l10n.nutritionScanFailed), findsOneWidget);
    });

    storeWidgetTest('the typed search becomes the manual entry\'s name',
        (tester) async {
      await pumpForm(tester, fetcher: (_) => Completer<String>().future);
      await search(tester, 'oat');
      await tester.tap(find.text('Enter manually'));
      await tester.pump();
      final name = find.widgetWithText(TextField, 'Item name');
      String text() => tester.widget<TextField>(name).controller!.text;
      expect(text(), 'oat');
      await search(tester, 'oat cake');
      expect(text(), 'oat cake');
      await tester.enterText(name, 'Oat cake, plain');
      await search(tester, 'rice');
      expect(text(), 'Oat cake, plain');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(foodLookupLimit);
    });

    storeWidgetTest('a name only carried over does not ask before leaving',
        (tester) async {
      await open(tester);
      await search(tester, 'zzz');
      await tester.ensureVisible(find.text('Enter manually'));
      await tester.tap(find.text('Enter manually'));
      await tester.pump();
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(find.byType(NutritionLogSheet), findsNothing);
    });

    storeWidgetTest('Add with no name says what is missing', (tester) async {
      await pumpForm(tester);
      await tester.tap(find.text('Enter manually'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pump();
      expect(find.text('Enter a name for the food.'), findsOneWidget);
      expect(said(tester), ['Enter a name for the food.']);
      final name = find.widgetWithText(TextField, 'Item name');
      expect(tester.widget<TextField>(name).focusNode!.hasFocus, isTrue);
      await tester.enterText(name, 'Oats');
      await tester.pump();
      expect(find.text('Enter a name for the food.'), findsNothing);
    });

    storeWidgetTest('Enter manually says whether it is open', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpForm(tester);
      final toggle = find.text('Enter manually');
      expect(tester.getSemantics(toggle),
          isSemantics(label: 'Enter manually', isButton: true,
              hasExpandedState: true, isExpanded: false));
      await tester.tap(toggle);
      await tester.pump();
      expect(tester.getSemantics(toggle),
          isSemantics(hasExpandedState: true, isExpanded: true));
      handle.dispose();
    });

    storeWidgetTest('the search box is focused at once only with nothing to tap',
        (tester) async {
      bool focused() => tester
          .widget<TextField>(
              find.widgetWithText(TextField, l10n.nutritionSearchHint))
          .focusNode!
          .hasFocus;
      await pumpForm(tester);
      expect(focused(), isTrue);
      await tester.pumpWidget(const SizedBox());
      await pumpForm(tester, recent: const [porridge]);
      expect(focused(), isFalse);
    });

    storeWidgetTest('focus goes to the search box when its control leaves',
        (tester) async {
      final handle = tester.ensureSemantics();
      final moved = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      await pumpForm(tester, recent: const [porridge]);
      messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, (m) async {
        if (m is Map && m['type'] == 'focus') moved.add(m['nodeId']);
        return null;
      });
      addTearDown(() => messenger.setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility, null));
      final box = find.widgetWithText(TextField, l10n.nutritionSearchHint);
      final node = tester.getSemantics(
          find.descendant(of: box, matching: find.byType(EditableText)));
      expect(node, isSemantics(isTextField: true));
      final id = node.id;
      bool focused() => tester.widget<TextField>(box).focusNode!.hasFocus;

      await tapAndAdd(tester, find.text('Porridge'), 1);
      expect(moved, isEmpty, reason: 'the tapped row is still there');
      await tester.tap(find.widgetWithText(TextButton, 'Undo'));
      await pumpUntil(tester, () => tester.any(find.text('Porridge removed')),
          describe: 'the undo to land');
      await tester.pump();
      expect(moved, [id]);
      expect(focused(), isFalse, reason: 'focusing it opens the keyboard');
      await pastDoubleTap(tester);

      await tester.tap(find.text('Enter manually'));
      await tester.pump();
      await tester.enterText(
          find.widgetWithText(TextField, 'Item name'), 'Banana');
      await tester.pump();
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      addTearDown(() => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic);
      await tapAndAdd(tester, find.widgetWithText(FilledButton, 'Add'), 1);
      expect(moved, [id, id]);
      expect(focused(), isTrue, reason: 'a hardware keyboard is in use');
      handle.dispose();
    });

    Future<Finder> openPortion(WidgetTester tester,
        {ThemeData? theme}) async {
      await pumpForm(tester,
          theme: theme, fetcher: (_) async => jsonEncode(_sample));
      await search(tester, 'oats');
      await tester.pump(const Duration(milliseconds: 400));
      await pumpUntil(tester, () => tester.any(find.text('Rolled Oats')),
          describe: 'the result to render');
      await tester.tap(find.text('Rolled Oats'));
      await tester.pumpAndSettle();
      return find.widgetWithText(TextField, 'Portion (g)');
    }

    storeWidgetTest('a portion may be a decimal, with a comma too, and the '
        'keyboard\'s Done adds it', (tester) async {
      final portion = await openPortion(tester);
      expect(find.text('389 kcal · Protein 17 g · Carbs 0 g · Fat 0 g'),
          findsOneWidget);
      final add = find.descendant(
          of: find.byType(AlertDialog), matching: find.byType(FilledButton));
      for (final bad in ['', '0', '10001']) {
        await tester.enterText(portion, bad);
        await tester.pump();
        expect(find.text('Enter a value between 0.1 and 10,000.'),
            findsOneWidget, reason: 'portion "$bad"');
        expect(tester.widget<FilledButton>(add).onPressed, isNull);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
        expect(find.byType(AlertDialog), findsOneWidget);
      }
      await tester.enterText(portion, '62,5');
      await tester.pump();
      expect(find.textContaining('Enter a value'), findsNothing);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await pumpUntil(
          tester, () => tester.any(find.text('Rolled Oats added')),
          describe: 'the add to land');
      final sheet = tester.widget<NutritionLogSheet>(
          find.byType(NutritionLogSheet));
      expect(sheet.store.rows.single['calories'], 243);
    });

    storeWidgetTest('Undo and Cancel are readable in the light theme',
        (tester) async {
      double ratio(Color a, Color b) {
        final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
        return x > y ? x / y : y / x;
      }

      Color ink(Finder text) =>
          tester.renderObject<RenderParagraph>(text).text.style!.color!;
      final scheme = AppTheme.light.colorScheme;
      await openPortion(tester, theme: AppTheme.light);
      final dialog = tester.widget<Material>(find
          .descendant(
              of: find.byType(AlertDialog), matching: find.byType(Material))
          .first);
      expect(ratio(ink(find.text('Cancel')), dialog.color!),
          greaterThanOrEqualTo(4.5));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await pumpUntil(tester, () => tester.any(find.text('Undo')),
          describe: 'the add to land');
      await pastDoubleTap(tester);
      await tester.pumpAndSettle();
      expect(ratio(ink(find.text('Undo')), scheme.surfaceContainer),
          greaterThanOrEqualTo(4.5));
    });

    worstCaseTestWidgets('Portion dialog over the keyboard',
        (tester, locale) async {
      final f = await _store('portion_worst_');
      final t = l10nFor(locale);
      try {
        await tester.pumpWidget(worstCaseApp(
          locale: locale,
          home: NutritionLogSheet(
            store: f.store,
            initialSlot: 'breakfast',
            fetcher: (_) async => jsonEncode({
              'products': [
                {
                  'code': '1',
                  'product_name':
                      'Wholemeal porridge with banana and peanut butter',
                  'nutriments': {
                    'energy-kcal_100g': 389,
                    'fiber_100g': 3,
                    'sugars_100g': 3,
                    'sodium_100g': 1,
                    'saturated-fat_100g': 3,
                    'cholesterol_100g': 1,
                  },
                },
              ],
            }),
          ),
        ));
        await tester.pump();
        await tester.enterText(find.byType(TextField).first, 'porridge');
        await tester.pump(const Duration(milliseconds: 400));
        final result = find.textContaining('Wholemeal');
        await pumpUntil(tester, () => tester.any(result),
            describe: 'the result to render');
        await tester.ensureVisible(result);
        await tester.pump();
        await tester.tap(result);
        await tester.pumpAndSettle();
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        tester.view.padding = FakeViewPadding.zero;
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        await tester.enterText(
            find.descendant(of: dialog, matching: find.byType(TextField)), '');
        await tester.pumpAndSettle();
        expectNoOverflow(tester, 'the portion dialog');
        final last =
            find.textContaining('${t.nutritionCholesterol} 0 mg');
        await tester.ensureVisible(last);
        await tester.pump();
        expect(tester.getRect(last).bottom,
            lessThanOrEqualTo(kWorstCasePhone.height - 260));
        expect(
            tester
                .getRect(find.descendant(
                    of: dialog, matching: find.byType(FilledButton)))
                .bottom,
            lessThanOrEqualTo(kWorstCasePhone.height - 260));
      } finally {
        f.dir.deleteSync(recursive: true);
      }
    });

    worstCaseTestWidgets('Food lists and the added bar', (tester, locale) async {
      final f = await _store('lists_worst_');
      final t = l10nFor(locale);
      const long = 'Wholemeal porridge with banana and peanut butter';
      try {
        await tester.pumpWidget(worstCaseApp(
          locale: locale,
          home: NutritionLogSheet(
            store: f.store,
            initialSlot: 'breakfast',
            recentFor: (_) => const [
              FoodEntry(id: 'a', itemName: long, calories: 1390),
            ],
            saved: [
              SavedFoodOption(
                name: long,
                detail: t.nutritionRecipeMeta(12, 4),
                kcal: 1640,
                isRecipe: true,
                onLog: (_, __) async => true,
                onDelete: (_) async {},
              ),
            ],
          ),
        ));
        await tester.pump();
        await walkScrollable(
            tester, find.byType(Scrollable).first, 'Food lists');
        await tester.ensureVisible(find.text(long).first);
        await tester.pump();
        await tester.tap(find.text(long).first);
        await pumpUntil(
            tester, () => tester.any(find.text(t.nutritionAddedCount(1))),
            describe: 'the add to land');
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        tester.view.padding = FakeViewPadding.zero;
        await tester.pump();
        expectNoOverflow(tester, 'the added bar over the keyboard');
        expect(find.byIcon(Icons.check_circle_outline), findsOneWidget,
            reason: 'says "added" when the long name cuts the sentence');
        expect(
            tester
                .getRect(find.widgetWithText(FilledButton, t.nutritionAddDone))
                .bottom,
            lessThanOrEqualTo(kWorstCasePhone.height - 260));
        expect(
            tester.getSize(find.byType(SingleChildScrollView).first).height,
            greaterThanOrEqualTo(
                tester.getSize(find.byType(TextField).first).height),
            reason: 'room for the search field above the bar');
      } finally {
        f.dir.deleteSync(recursive: true);
      }
    });
  });

  // A full-bleed camera page: the camera runs under both system bars, and
  // every control over it keeps clear of them.
  group('BarcodeScanView', () {
    const cameraKey = Key('camera');
    const statusBar = 24.0;
    const phone = Size(360, 780);
    Widget view({bool permissionDenied = false}) => BarcodeScanView(
          permissionDenied: permissionDenied,
          camera: const ColoredBox(key: cameraKey, color: Colors.black),
        );
    Widget app(Widget home) => MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: home,
        );
    void useSystemBars(WidgetTester tester) {
      tester.view.physicalSize = phone;
      tester.view.devicePixelRatio = 1;
      const insets =
          FakeViewPadding(top: statusBar, bottom: kThreeButtonNavBar);
      tester.view.viewPadding = insets;
      tester.view.padding = insets;
      addTearDown(tester.view.reset);
    }

    testWidgets(
        'the hint clears the 3-button bar and the back button and title the '
        'status bar, with the camera under both', (tester) async {
      useSystemBars(tester);
      await tester.pumpWidget(app(view()));

      final hint = tester.getRect(find.byKey(const Key('barcode-scan-hint')));
      expect(hint.bottom,
          lessThanOrEqualTo(phone.height - kThreeButtonNavBar - 32),
          reason: 'the hint keeps its 32 dp gap above the nav bar, not above '
              'the screen edge the bar covers');
      expect(hint.left, greaterThanOrEqualTo(16));
      expect(hint.right, lessThanOrEqualTo(phone.width - 16));

      for (final control in [
        find.text('Scan barcode'),
        find.byType(BackButton),
      ]) {
        expect(tester.getRect(control).top, greaterThanOrEqualTo(statusBar));
      }
      expect(
          tester.getRect(find.byKey(const Key('barcode-scan-top-bar'))).top, 0,
          reason: 'the scrim runs up under the status bar');

      final camera = tester.getRect(find.byKey(cameraKey));
      expect(camera, Offset.zero & phone,
          reason: 'the camera stays full-bleed behind both system bars');
    });

    testWidgets('a denied camera keeps the title and Open settings clear of '
        'both system bars', (tester) async {
      useSystemBars(tester);
      await tester.pumpWidget(app(view(permissionDenied: true)));
      expect(tester.getRect(find.text('Scan barcode')).top,
          greaterThanOrEqualTo(statusBar));
      expect(tester.getRect(find.byType(OutlinedButton)).bottom,
          lessThanOrEqualTo(phone.height - kThreeButtonNavBar));
    });

    testWidgets('Back pops the scanner with no code', (tester) async {
      String? popped = 'unset';
      await tester.pumpWidget(app(Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            popped = await Navigator.of(context)
                .push<String>(MaterialPageRoute(builder: (_) => view()));
          },
          child: const Text('open'),
        ),
      )));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(popped, isNull);
    });

    worstCaseTestWidgets('Barcode scanner', (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(locale: locale, home: view()));
      final hint = find.byKey(const Key('barcode-scan-hint'));
      final title = find.text(l10nFor(locale).nutritionScanBarcode);
      expect(tester.getRect(hint).top,
          greaterThanOrEqualTo(tester.getRect(title).bottom),
          reason: 'the hint and the wrapped title do not overlap');
      await tester.ensureVisible(hint);
      await tester.pump();
      expect(tester.getRect(hint).bottom,
          lessThanOrEqualTo(kWorstCasePhone.height - kThreeButtonNavBar));
    });

    worstCaseTestWidgets('Barcode scanner without camera permission',
        (tester, locale) async {
      await tester.pumpWidget(
          worstCaseApp(locale: locale, home: view(permissionDenied: true)));
      final settings = find.text(l10nFor(locale).nutritionScanOpenSettings);
      await tester.ensureVisible(settings);
      await tester.pump();
      expect(tester.getRect(settings).bottom,
          lessThanOrEqualTo(kWorstCasePhone.height - kThreeButtonNavBar));
    });
  });
}
