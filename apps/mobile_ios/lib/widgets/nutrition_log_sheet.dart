import 'dart:async';

import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show FocusSemanticEvent;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:ui_kit/ui_kit.dart'
    show
        AppSpace,
        FieldColumn,
        FieldPair,
        ListCard,
        PageHeading,
        SectionHeader;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

import '../a11y_announce.dart';
import '../auth_error.dart' show friendlyError;
import '../catalogue_browse.dart' show fold;
import '../deleted_items.dart' show DeletePromise;
import '../diary_day.dart';
import '../food_composer.dart';
import '../food_memory.dart' show recentFoods;
import '../food_search.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/list_format.dart';
import '../l10n/locale_support.dart';
import '../l10n/number_format.dart';
import '../local_food_store.dart';
import '../nutrition_totals.dart';
import '../offline_sync_store.dart' show AccountMark, SyncState;
import '../typed_decimal.dart';
import 'char_limit_counter.dart';
import 'confirm_destructive.dart';
import 'delete_item_dialog.dart';
import 'food_estimate_badge.dart';
import 'full_screen_form.dart';
import 'text_measure.dart';
import '../screen_names.dart';

/// A saved meal or recipe the composer offers under the recent foods.
///
/// [onLog] takes the meal the runner chose, or null to keep the saved one,
/// [savedSlots]. It writes the entries to the composer's own [LocalFoodStore] and
/// resolves false when it could not; the composer says what was added, offers
/// the undo and leaves the sync to its caller. [onDelete] runs after the
/// composer has confirmed, and throws when the delete failed.
class SavedFoodOption {
  const SavedFoodOption({
    required this.name,
    required this.detail,
    required this.isRecipe,
    required this.onLog,
    this.kcal,
    this.savedSlots = const [],
    this.onDelete,
    this.canRestore,
    this.id,
  });

  /// The same for the same saved meal or recipe each time the options are
  /// built, so a form that follows its stores knows the row it already shows.
  final Object? id;

  final String name;
  final String detail;
  final double? kcal;
  final bool isRecipe;
  final List<String> savedSlots;
  final Future<bool> Function(String? slot, DateTime startedAt) onLog;
  final Future<void> Function(DeletePromise promise)? onDelete;

  /// Whether Recently deleted will keep this one, as far as the phone knows.
  /// The delete then offers both outcomes (decisions § 3555).
  final bool Function()? canRestore;
}

String _slotLabel(AppLocalizations l10n, String slot) => switch (slot) {
      'breakfast' => l10n.nutritionSlotBreakfast,
      'lunch' => l10n.nutritionSlotLunch,
      'dinner' => l10n.nutritionSlotDinner,
      _ => l10n.nutritionSlotSnack,
    };

/// Open the nutrition log composer as a fullscreen dialog. It stays open after
/// each food, and resolves `true` once it closes, by any way out, if anything
/// was logged (so the caller can kick a sync); null otherwise.
///
/// Flutter twin of web `/nutrition/log`: search Open Food Facts -> tap a
/// result -> confirm portion, with manual macro entry as the no-match
/// fallback. Writes through [LocalFoodStore] so logging works offline.
///
/// [diaryDate] is the `YYYY-MM-DD` day the caller is viewing; the entry is
/// stamped inside that day rather than at now, so a forgotten yesterday can be
/// back-filled. Null (the quick-log entry points, which are always about today)
/// stamps now.
///
/// [initialSlot] opens the form on one meal, named in its title; without it
/// the meal is a field, preset from the clock. [recentFor] lists the foods to
/// offer for a meal in one tap, and [saved] the saved meals and recipes.
Future<bool?> showNutritionLogSheet({
  required BuildContext context,
  required LocalFoodStore store,
  String? diaryDate,
  String? initialSlot,
  List<FoodEntry> Function(String slot)? recentFor,
  List<SavedFoodOption> saved = const [],
  ValueListenable<List<SavedFoodOption>>? savedSource,
}) async {
  final l10n = AppLocalizations.of(context);
  final formKey = GlobalKey<_NutritionLogSheetState>();
  final day = diaryDate == null ? null : diaryWindow(diaryDate)?.start;
  final title = initialSlot != null
      ? l10n.nutritionAddToMeal(_slotLabel(l10n, initialSlot))
      : day == null || isDiaryToday(diaryDate!, DateTime.now())
          ? l10n.nutritionLogTitle
          : l10n.nutritionDayLogHeadingFor(formatDateMed(
              day, localeToTag(Localizations.localeOf(context))));
  var added = false;
  await showFullScreenForm<void>(
    context,
    name: ScreenName.nutritionLog,
    title: title,
    isDirty: () => formKey.currentState?.isDirty ?? false,
    isBusy: () => formKey.currentState?.isBusy ?? false,
    builder: (ctx) => NutritionLogSheet(
      key: formKey,
      store: store,
      diaryDate: diaryDate,
      initialSlot: initialSlot,
      recentFor: recentFor,
      saved: saved,
      savedSource: savedSource,
      onAdded: () => added = true,
    ),
  );
  return added ? true : null;
}

/// Returns a raw scanned barcode string, or null if the scan was cancelled.
typedef BarcodeScanner = Future<String?> Function(BuildContext context);

/// Read the USDA FoodData Central key from the env bundle, fail-closed: an
/// unconfigured build (or a test that never loaded dotenv) yields '' so the
/// USDA source is simply not queried — Open Food Facts still works.
String _usdaKeyFromEnv() {
  if (!dotenv.isInitialized) return '';
  return dotenv.env['USDA_FDC_API_KEY'] ?? '';
}

class NutritionLogSheet extends StatefulWidget {
  final LocalFoodStore store;

  /// Test seam — inject a canned food-source fetcher.
  final FoodFetcher? fetcher;

  /// Test seam — inject the camera-scan source so the lookup-on-scan path is
  /// drivable without a real camera. Defaults to the live [MobileScanner]
  /// screen at the call site.
  final BarcodeScanner? scanner;

  /// Test seam — override the USDA key (defaults to the env-bundle value).
  final String? usdaApiKey;

  /// `YYYY-MM-DD` day the entry belongs to; null stamps now.
  final String? diaryDate;

  /// The meal the form is for; null asks, starting from the clock.
  final String? initialSlot;

  /// The foods to offer for a meal in one tap, best first.
  final List<FoodEntry> Function(String slot)? recentFor;

  final List<SavedFoodOption> saved;

  /// [saved] as it is now, for a form that stays open while a saved meal is
  /// restored or changed elsewhere. Used in place of [saved] when given.
  final ValueListenable<List<SavedFoodOption>>? savedSource;

  /// Called on every write to [store].
  final VoidCallback? onAdded;
  const NutritionLogSheet({
    super.key,
    required this.store,
    this.fetcher,
    this.scanner,
    this.usdaApiKey,
    this.diaryDate,
    this.initialSlot,
    this.recentFor,
    this.saved = const [],
    this.savedSource,
    this.onAdded,
  });

  @override
  State<NutritionLogSheet> createState() => _NutritionLogSheetState();
}

/// Recent foods shown above the saved meals, which would otherwise start more
/// than a screen down.
const _recentFirst = 5;

const _maxMatches = 5;

class _NutritionLogSheetState extends State<NutritionLogSheet> {
  final _queryCtl = TextEditingController();
  final _queryFocus = FocusNode();
  final _manualNameFocus = FocusNode();

  /// Seeded from the clock in [initState], not from a literal: the composer
  /// used to open on breakfast whatever the hour, so every dinner was one
  /// unprompted dropdown away from being filed in the morning.
  late String _mealSlot;

  /// Whether the runner chose [_mealSlot], by opening the form on a meal or
  /// picking one, rather than the clock.
  late bool _slotChosen = widget.initialSlot != null;

  /// Read once per meal, not per build: a list that reordered itself after
  /// each add would put another food under the next tap.
  late List<FoodEntry> _recent;

  /// With nothing to tap, typing is the only way on.
  late final bool _searchFirst;

  /// The log's own foods, read when a search starts, and those that match it.
  List<FoodEntry>? _known;
  List<FoodEntry> _matches = const [];

  late final AccountMark _mark;

  /// Saved rows hidden while their delete is written, by [_savedKey].
  final _deleted = <Object>{};

  /// One per saved row, not focusable itself: it leads to the row inside it.
  final _savedRows = <Object, FocusNode>{};

  List<SavedFoodOption> get _saved =>
      widget.savedSource?.value ?? widget.saved;

  static Object _savedKey(SavedFoodOption o) => o.id ?? o;

  /// A row the stores no longer hold needs no hiding, and one restored later
  /// under the same id has to show.
  void _onSavedChanged() {
    if (!mounted) return;
    final held = {for (final o in _saved) _savedKey(o)};
    setState(() {
      _deleted.removeWhere((key) => !held.contains(key));
      for (final key in _savedRows.keys.toList()) {
        if (!held.contains(key)) _savedRows.remove(key)!.dispose();
      }
    });
  }

  bool _searching = false;
  bool _searched = false;
  bool _searchFailed = false;
  List<FoodSearchResult> _results = const [];
  Timer? _debounce;

  /// Numbers each search, so an answer to an older one is dropped.
  int _searchNo = 0;
  bool _manualOpen = false;

  /// The manual name as carried over from the search box, not typed there.
  String _carriedName = '';
  bool _nameMissing = false;
  bool _picking = false;

  /// Writes run one at a time in the order tapped, so each can tell which rows
  /// it created.
  Future<void> _writes = Future.value();
  int _inFlight = 0;
  bool _scanning = false;
  String? _scanError;
  String? _error;

  int _addedCount = 0;
  String? _message;
  bool _removed = false;
  String? _lastItem;
  List<String> _lastIds = const [];

  /// Holds off the second tap of a double tap, which can land on a control
  /// that has just moved under it: Done and Undo after any write, and the rows
  /// too when the write also changed the list ([_listMoved]).
  Timer? _settling;
  bool _listMoved = false;

  /// Rows waiting out their own double tap; every other row stays live.
  final _resting = <Object, Timer?>{};

  final _manualName = TextEditingController();
  final _manualKcal = TextEditingController();
  final _manualProtein = TextEditingController();
  final _manualCarbs = TextEditingController();
  final _manualFat = TextEditingController();
  final _manualFiber = TextEditingController();
  final _manualSugar = TextEditingController();
  final _manualSodium = TextEditingController();
  final _manualSatFat = TextEditingController();
  final _manualCholesterol = TextEditingController();

  bool get _saving => _inFlight > 0;
  bool get _isSettling => _settling?.isActive ?? false;
  bool get _blocked => _saving || _isSettling;
  bool get _rowsHeld => _listMoved && _isSettling;

  /// A save in flight; the form cannot be closed until it lands.
  bool get isBusy => _saving;

  // Only the manual-entry composer holds loseable work: a search query /
  // its results and the meal-slot pick are one tap to recreate, and a
  // search pick logs immediately through the portion dialog.
  bool get isDirty => _manualFields.any((c) =>
      c.text.trim().isNotEmpty &&
      (c != _manualName || c.text != _carriedName));

  List<TextEditingController> get _manualFields => [
        _manualName,
        _manualKcal,
        _manualProtein,
        _manualCarbs,
        _manualFat,
        _manualFiber,
        _manualSugar,
        _manualSodium,
        _manualSatFat,
        _manualCholesterol,
      ];

  @override
  void initState() {
    super.initState();
    _mealSlot = widget.initialSlot ?? mealSlotForTime(_startedAt());
    _recent = _recentFoods();
    _searchFirst = _recent.isEmpty && _saved.isEmpty;
    _mark = widget.store.accountMark();
    widget.store.addListener(_closeIfWiped);
    widget.savedSource?.addListener(_onSavedChanged);
  }

  /// Sign-out empties the store. What this form still holds, typed or listed,
  /// is the departed account's, and an add would file it under the next one.
  void _closeIfWiped() {
    if (!mounted || _mark.stands) return;
    final route = ModalRoute.of(context);
    if (route == null || route.isFirst || !route.isActive) return;
    final navigator = Navigator.of(context);
    if (route.isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(route);
    }
  }

  DateTime _startedAt() =>
      entryTimestampFor(widget.diaryDate ?? '', DateTime.now());

  List<FoodEntry> _recentFoods() =>
      widget.recentFor?.call(_mealSlot) ?? const [];

  @override
  void dispose() {
    _debounce?.cancel();
    widget.store.removeListener(_closeIfWiped);
    widget.savedSource?.removeListener(_onSavedChanged);
    _settling?.cancel();
    for (final t in _resting.values) {
      t?.cancel();
    }
    for (final row in _savedRows.values) {
      row.dispose();
    }
    _queryCtl.dispose();
    _queryFocus.dispose();
    _manualNameFocus.dispose();
    for (final c in _manualFields) {
      c.dispose();
    }
    super.dispose();
  }

  void _onQuery(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), _runSearch);
    _searchNo++;
    setState(() {
      _matchKnown();
      if (_manualOpen) _carryName();
    });
  }

  /// Finds the typed words among the foods already in the log, which needs no
  /// signal.
  void _matchKnown() {
    final words = fold(_queryCtl.text.trim())
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty);
    if (words.isEmpty) {
      _matches = const [];
      return;
    }
    final rows = widget.store.rows;
    final known = _known ??= recentFoods(rows.map(FoodEntry.fromRow),
        slot: _mealSlot, limit: rows.length);
    _matches = known
        .where((e) {
          final name = fold(e.itemName);
          return words.every(name.contains);
        })
        .take(_maxMatches)
        .toList();
  }

  /// Starts the manual entry from the search, until anything is typed in it.
  void _carryName() {
    if (isDirty) return;
    _carriedName = _queryCtl.text.trim();
    _manualName.text = _carriedName;
  }

  void _resetSearch() {
    _debounce?.cancel();
    _searchNo++;
    _queryCtl.clear();
    _known = null;
    _matches = const [];
    _results = const [];
    _searching = false;
    _searched = false;
    _searchFailed = false;
    if (!isDirty) _manualName.clear();
    _carriedName = '';
  }

  Future<void> _runSearch() async {
    final q = _queryCtl.text.trim();
    final no = ++_searchNo;
    if (q.isEmpty) {
      setState(() {
        _results = const [];
        _searching = false;
        _searched = false;
        _searchFailed = false;
      });
      return;
    }
    final l10n = AppLocalizations.of(context);
    setState(() {
      _searching = true;
      _searchFailed = false;
    });
    announceForAccessibility(context, l10n.nutritionSearching);
    var found = const <FoodSearchResult>[];
    var failed = false;
    try {
      found = await searchFoodSources(
        q,
        fetcher: widget.fetcher,
        usdaApiKey: widget.usdaApiKey ?? _usdaKeyFromEnv(),
        lang: activeLocaleTag,
      );
    } catch (_) {
      // Distinguish a failed search from a genuinely empty one so the user
      // sees a retry affordance, not a misleading "no matches".
      failed = true;
    }
    if (!mounted || no != _searchNo) return;
    setState(() {
      _results = found;
      _searching = false;
      _searched = true;
      _searchFailed = failed;
    });
    final total = found.length + _matches.length;
    announceForAccessibility(
        context,
        failed
            ? l10n.nutritionSearchFailed
            : total == 0
                ? l10n.nutritionNoResults
                : l10n.nutritionSearchFound(total));
  }

  Future<void> _scan() async {
    final l10n = AppLocalizations.of(context);
    void fail(String message) {
      setState(() {
        _scanning = false;
        _scanError = message;
      });
      announceForAccessibility(context, message);
    }

    setState(() {
      _scanning = true;
      _scanError = null;
    });
    // L4: the entire camera-scan + lookup path is auxiliary to the manual log
    // path. Any failure here (no camera, permission denied, network, parse)
    // degrades to a message + the always-present search / manual fallback —
    // it must never break the composer.
    try {
      final scanner = widget.scanner ?? _showScannerScreen;
      final raw = await scanner(context);
      if (!mounted) return;
      if (raw == null) {
        setState(() => _scanning = false);
        return;
      }
      announceForAccessibility(context, l10n.nutritionScanLookingUp);
      final result =
          await lookupBarcode(raw, fetcher: widget.fetcher, lang: activeLocaleTag);
      if (!mounted) return;
      if (result == null) {
        fail(l10n.nutritionScanNotFound);
        return;
      }
      setState(() => _scanning = false);
      await _pick(result);
    } catch (e) {
      debugPrint('nutrition_log_sheet: barcode scan failed: $e');
      if (!mounted) return;
      fail(l10n.nutritionScanFailed);
    }
  }

  Future<String?> _showScannerScreen(BuildContext context) {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        settings: ScreenName.barcodeScan.settings,
        builder: (_) => const _BarcodeScanScreen(),
      ),
    );
  }

  Future<void> _pick(FoodSearchResult r) async {
    if (_picking || _rowsHeld) return;
    _picking = true;
    final grams = await showDialog<double>(
      context: context,
      builder: (_) => _PortionDialog(result: r),
    );
    _picking = false;
    if (grams == null || !mounted) return;
    final m = scalePortion(r, grams);
    await _log(
      itemName: r.name,
      calories: m.calories.toDouble(),
      proteinG: m.proteinG.toDouble(),
      carbsG: m.carbsG.toDouble(),
      fatG: m.fatG.toDouble(),
      fiberG: m.fiberG?.toDouble(),
      sugarG: m.sugarG?.toDouble(),
      sodiumMg: m.sodiumMg?.toDouble(),
      saturatedFatG: m.saturatedFatG?.toDouble(),
      cholesterolMg: m.cholesterolMg?.toDouble(),
      productRef: '${r.source.name}:${r.code}',
    );
  }

  Future<void> _logRecent(FoodEntry e) {
    final slot = _mealSlot;
    return _tapRow(e.id, e.itemName, () async {
      await widget.store.logAgain(e,
          mark: _mark, startedAt: _startedAt(), mealSlot: slot);
      return true;
    });
  }

  Future<void> _logSaved(SavedFoodOption o) {
    final slot = _slotChosen ? _mealSlot : null;
    return _tapRow(_savedKey(o), o.name, () => o.onLog(slot, _startedAt()));
  }

  Future<void> _tapRow(
      Object row, String name, Future<bool> Function() write) async {
    if (_rowsHeld || _resting.containsKey(row)) return;
    _resting[row] = null;
    await _add(name, write);
    if (!mounted) return;
    _resting[row] = Timer(kDoubleTapTimeout, () => _resting.remove(row));
  }

  Future<void> _deleteSaved(SavedFoodOption o) async {
    final l10n = AppLocalizations.of(context);
    final title = o.isRecipe
        ? l10n.nutritionDeleteRecipeTitle
        : l10n.nutritionDeleteTemplateTitle;
    final confirmLabel =
        o.isRecipe ? l10n.nutritionDeleteRecipe : l10n.nutritionDeleteTemplate;
    var promise = DeletePromise.none;
    if (o.canRestore?.call() ?? false) {
      final choice = await askWhichDelete(
        context,
        title: title,
        body: l10n.recentlyDeletedChoice,
        confirmLabel: confirmLabel,
        untilClosed: true,
      );
      if (choice == null || !mounted) return;
      promise = choice.promise;
    } else {
      final ok = await confirmDestructive(
        context,
        title: title,
        body: o.isRecipe
            ? l10n.nutritionDeleteRecipeMessage(o.name)
            : l10n.nutritionDeleteTemplateMessage(o.name),
        confirmLabel: confirmLabel,
        untilClosed: true,
      );
      if (!ok || !mounted) return;
    }
    final key = _savedKey(o);
    final next = _saved
        .skipWhile((x) => _savedKey(x) != key)
        .skip(1)
        .where((x) => !_deleted.contains(_savedKey(x)))
        .firstOrNull;
    setState(() {
      _deleted.add(key);
      _error = null;
    });
    try {
      await o.onDelete!(promise);
    } catch (e) {
      debugPrint('nutrition_log_sheet: saved delete failed: $e');
      if (!mounted) return;
      final reason = friendlyError(l10n, e);
      setState(() {
        _deleted.remove(key);
        _error = o.isRecipe
            ? l10n.nutritionRecipeDeleteFailed(reason)
            : l10n.nutritionTemplateDeleteFailed(reason);
      });
      announceForAccessibility(context, _error!);
      return;
    }
    if (!mounted) return;
    announceForAccessibility(context, l10n.nutritionEntryRemoved(o.name));
    _focusSaved(next);
  }

  void _focusSaved(SavedFoodOption? next) {
    final row = next == null
        ? null
        : _savedRows[_savedKey(next)]?.traversalDescendants.firstOrNull;
    if (row == null) {
      _focusSearch();
    } else {
      _moveFocus(row);
    }
  }

  Future<void> _saveManual() async {
    if (_blocked) return;
    final name = _manualName.text.trim();
    if (name.isEmpty) {
      setState(() => _nameMissing = true);
      _manualNameFocus.requestFocus();
      announceForAccessibility(
          context, AppLocalizations.of(context).nutritionItemNameRequired);
      return;
    }
    if (refuseTooLong(context, [_manualName])) return;
    await _log(
      itemName: name,
      calories: parseTypedDecimal(_manualKcal.text),
      proteinG: parseTypedDecimal(_manualProtein.text),
      carbsG: parseTypedDecimal(_manualCarbs.text),
      fatG: parseTypedDecimal(_manualFat.text),
      fiberG: parseTypedDecimal(_manualFiber.text),
      sugarG: parseTypedDecimal(_manualSugar.text),
      sodiumMg: parseTypedDecimal(_manualSodium.text),
      saturatedFatG: parseTypedDecimal(_manualSatFat.text),
      cholesterolMg: parseTypedDecimal(_manualCholesterol.text),
      manual: true,
    );
  }

  Future<void> _log({
    required String itemName,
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
    bool manual = false,
  }) {
    final slot = _mealSlot;
    return _add(itemName, manual: manual, () async {
      await widget.store.createLocal(
        mark: _mark,
        startedAt: _startedAt(),
        itemName: itemName,
        mealSlot: slot,
        calories: calories,
        proteinG: proteinG,
        carbsG: carbsG,
        fatG: fatG,
        fiberG: fiberG,
        sugarG: sugarG,
        sodiumMg: sodiumMg,
        saturatedFatG: saturatedFatG,
        cholesterolMg: cholesterolMg,
        productRef: productRef,
      );
      return true;
    });
  }

  /// Runs [write] and keeps the ids it created, which is what Undo removes. A
  /// saved meal writes several rows, and one that stops partway is taken back
  /// so that trying again cannot log its first foods twice; what could not be
  /// taken back is left to Undo. Only a [manual] add spends the typed fields.
  Future<void> _add(
    String name,
    Future<bool> Function() write, {
    bool manual = false,
  }) async {
    final l10n = AppLocalizations.of(context);
    final query = _queryCtl.text;
    final (:ok, :ids) = await _inTurn(() => _write(write));
    if (!mounted) return;
    final searched = query.isNotEmpty && _queryCtl.text == query;
    setState(() {
      _inFlight--;
      _addedCount += ids.length;
      _lastIds = ids;
      _lastItem = name;
      if (!ok) {
        _error = l10n.nutritionSaveFailed;
        return;
      }
      _message = l10n.nutritionFoodAdded(name);
      _removed = false;
      _scanError = null;
      if (manual) {
        _manualOpen = false;
        for (final c in _manualFields) {
          c.clear();
        }
      }
      if (searched) _resetSearch();
    });
    final moved = ok && (manual || searched);
    _settle(listMoved: moved);
    announceForAccessibility(context, ok ? _message! : _error!);
    if (moved) _focusSearch();
  }

  Future<T> _inTurn<T>(Future<T> Function() body) {
    setState(() {
      _inFlight++;
      _error = null;
    });
    final turn = _writes.then((_) => body());
    _writes = turn.then((_) {});
    return turn;
  }

  void _settle({bool listMoved = false}) {
    _listMoved = listMoved || _rowsHeld;
    _settling?.cancel();
    _settling = Timer(kDoubleTapTimeout, () {});
  }

  Future<({bool ok, List<String> ids})> _write(
      Future<bool> Function() write) async {
    final store = widget.store;
    if (!_mark.stands) return (ok: false, ids: const <String>[]);
    final before = store.rowsById.keys.toSet();
    final ids = <String>{};
    void collect() {
      for (final f in store.rowsById.values) {
        if (f.syncState == SyncState.pendingCreate && !before.contains(f.id)) {
          ids.add(f.id);
        }
      }
    }

    var ok = false;
    store.addListener(collect);
    try {
      ok = await write();
    } catch (e) {
      debugPrint('nutrition_log_sheet: save failed: $e');
    } finally {
      store.removeListener(collect);
    }
    if (!_mark.stands) {
      // A meal's later foods can land after the store was emptied.
      await _remove(ids);
      return (ok: false, ids: const <String>[]);
    }
    if (ids.isNotEmpty) widget.onAdded?.call();
    return (ok: ok, ids: ok ? ids.toList() : (await _remove(ids)).left);
  }

  /// Deletes [ids] and returns those still in the store.
  Future<({List<String> left, Object? cause})> _remove(
      Iterable<String> ids) async {
    final left = <String>[];
    Object? cause;
    for (final id in ids) {
      try {
        await widget.store.deleteLocal(id);
      } catch (e) {
        debugPrint('nutrition_log_sheet: remove failed: $e');
        left.add(id);
        cause = e;
      }
    }
    return (left: left, cause: cause);
  }

  Future<void> _undo() async {
    if (_blocked) return;
    final l10n = AppLocalizations.of(context);
    final ids = _lastIds;
    final (:left, :cause) = await _inTurn(() => _remove(ids));
    if (!mounted) return;
    setState(() {
      _inFlight--;
      _addedCount -= ids.length - left.length;
      _lastIds = left;
      if (cause != null) {
        _error = l10n.nutritionDeleteFailed(friendlyError(l10n, cause));
        return;
      }
      _message = l10n.nutritionEntryRemoved(_lastItem!);
      _removed = true;
    });
    _settle();
    announceForAccessibility(context, cause == null ? _message! : _error!);
    if (left.isEmpty) _focusSearch();
  }

  /// The control just used is about to leave the screen, and focus would leave
  /// with it. A screen reader is moved without focusing the field, which would
  /// open the keyboard; a hardware keyboard needs the focus itself.
  void _focusSearch() => _moveFocus(_queryFocus);

  void _moveFocus(FocusNode target) {
    if (FocusManager.instance.highlightMode == FocusHighlightMode.traditional) {
      target.requestFocus();
    }
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted) return;
        target.context
            ?.findRenderObject()
            ?.sendSemanticsEvent(const FocusSemanticEvent());
      })
      ..ensureVisualUpdate();
  }

  void _done() {
    if (_blocked) return;
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final day = widget.initialSlot == null || widget.diaryDate == null
        ? null
        : diaryWindow(widget.diaryDate!)?.start;
    // The bar and the keyboard share a small phone's height, and the field
    // being typed in has to stay in view between them.
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    final browsing = _queryCtl.text.trim().isEmpty;
    final saved = [
      for (final o in _saved)
        if (!_deleted.contains(_savedKey(o))) o,
    ];
    final recentFirst = saved.isEmpty ? _recent.length : _recentFirst;
    // A typed manual entry is the one thing here with a Save to press; every
    // other way in logs at once, and leaves Done.
    final added = _message != null || _addedCount > 0;
    final EditorSave? save;
    if (_manualOpen &&
        (!added || _manualFields.any((c) => c.text.trim().isNotEmpty))) {
      save = EditorSave(
        label: l10n.nutritionAdd,
        busy: _saving,
        onPressed: _saveManual,
      );
    } else if (added) {
      save = EditorSave(
        label: l10n.nutritionAddDone,
        busy: _saving,
        onPressed: _done,
      );
    } else {
      save = null;
    }
    return FullScreenFormBody(
      save: save,
      secondary: _lastIds.isEmpty
          ? null
          : TextButton(
              style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.onSurface),
              onPressed: _saving ? null : _undo,
              child: Text(l10n.undoAction),
            ),
      status: _error == null && _message == null
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_error case final error?)
                  Text(
                    error,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.error),
                  )
                else
                  // The icon still says added or removed when a long name
                  // cuts the sentence.
                  Row(
                    children: [
                      Icon(
                        _removed
                            ? Icons.remove_circle_outline
                            : Icons.check_circle_outline,
                        size: 20,
                        color: theme.colorScheme.onSurface,
                      ),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: Text(
                          _message!,
                          maxLines: typing ? 1 : 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                if (_addedCount > 0 && !typing)
                  Text(l10n.nutritionAddedCount(_addedCount), style: muted),
              ],
            ),
      children: [
        FieldColumn(children: [
          if (widget.initialSlot == null)
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: _mealSlot,
              decoration: InputDecoration(labelText: l10n.nutritionMealSlot),
              items: [
                for (final s in mealSlots)
                  DropdownMenuItem(value: s, child: Text(_slotLabel(l10n, s))),
              ],
              onChanged: (v) => setState(() {
                _mealSlot = v ?? _mealSlot;
                _slotChosen = true;
                _recent = _recentFoods();
                _known = null;
                _matchKnown();
              }),
            )
          else if (day != null && !isDiaryToday(widget.diaryDate!, DateTime.now()))
            Text(
              formatDateMed(day, localeToTag(Localizations.localeOf(context))),
              style: muted,
            ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _queryCtl,
                  focusNode: _queryFocus,
                  autofocus: _searchFirst,
                  textInputAction: TextInputAction.search,
                  onChanged: _onQuery,
                  decoration: InputDecoration(
                    labelText: l10n.nutritionSearchHint,
                    prefixIcon: const Icon(Icons.search),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: l10n.nutritionScanBarcode,
                icon: _scanning
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.qr_code_scanner),
                onPressed: _scanning || _saving ? null : _scan,
              ),
            ],
          ),
        ]),
        if (_scanning)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(l10n.nutritionScanLookingUp),
          ),
        if (_scanError != null)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              _scanError!,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const SizedBox(height: 8),
        if (browsing) ...[
          if (_recent.isNotEmpty) ...[
            _heading(l10n.nutritionRecentHeading),
            for (final e in _recent.take(recentFirst)) _foodRow(l10n, e),
          ],
          if (saved.isNotEmpty) ...[
            _heading(l10n.nutritionSavedHeading),
            for (final o in saved)
              Focus(
                key: ValueKey(_savedKey(o)),
                focusNode: _savedRows[_savedKey(o)] ??= FocusNode(),
                canRequestFocus: false,
                skipTraversal: true,
                includeSemantics: false,
                child: _addRow(
                  l10n,
                  name: o.name,
                  detail: o.detail,
                  savedMeal: _slotChosen || o.savedSlots.isEmpty
                      ? null
                      : formatList(
                          l10n,
                          [for (final s in o.savedSlots) _slotLabel(l10n, s)],
                          kind: ListKind.plain,
                        ),
                  kcal: o.kcal,
                  onAdd: () => _logSaved(o),
                  onDelete: o.onDelete == null ? null : () => _deleteSaved(o),
                ),
              ),
          ],
          if (_recent.length > recentFirst) ...[
            _heading(l10n.nutritionRecentMoreHeading),
            for (final e in _recent.skip(recentFirst)) _foodRow(l10n, e),
          ],
        ] else if (_matches.isNotEmpty) ...[
          _heading(l10n.nutritionRecentHeading),
          for (final e in _matches) _foodRow(l10n, e),
        ],
        if (browsing)
          const SizedBox.shrink()
        else if (_searching)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(l10n.nutritionSearching),
          )
        else if (_results.isNotEmpty)
          ..._results.map((r) => ListCard.row(
                title: r.brand == null ? r.name : '${r.name} · ${r.brand}',
                titleMaxLines: foodNameLines(context),
                // The source as the title's badge rather than a trailing
                // value: it wraps under a long name instead of crowding it.
                badge: _SourceTag(source: r.source, l10n: l10n),
                subtitle: l10n.nutritionSearchKcalPer100g(r.calories100g.round()),
                onTap: () => _pick(r),
              ))
        else if (_searchFailed)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l10n.nutritionSearchFailed),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _runSearch,
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(l10n.nutritionSearchRetry),
                ),
              ],
            ),
          )
        else if (_searched && _matches.isEmpty)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(l10n.nutritionNoResults),
          ),
        const SizedBox(height: 8),
        MergeSemantics(
          child: Semantics(
            expanded: _manualOpen,
            child: TextButton.icon(
              icon: Icon(_manualOpen ? Icons.expand_less : Icons.expand_more),
              label: Text(l10n.nutritionManualEntry),
              onPressed: () => setState(() {
                _manualOpen = !_manualOpen;
                _nameMissing = false;
                if (_manualOpen) _carryName();
              }),
            ),
          ),
        ),
        if (_manualOpen) ...[
          FieldColumn(children: [
            TextField(
              controller: _manualName,
              buildCounter: charLimitCounter(_manualName, 200, onlyOver: true),
              focusNode: _manualNameFocus,
              decoration: InputDecoration(
                labelText: l10n.nutritionItemName,
                errorMaxLines: 4,
                errorText: _nameMissing ? l10n.nutritionItemNameRequired : null,
              ),
              onChanged: (_) => setState(() => _nameMissing = false),
            ),
            FieldPair(
              first: _numField(_manualKcal, l10n.nutritionCalories),
              second: _numField(_manualProtein, '${l10n.nutritionProtein} (g)'),
            ),
            FieldPair(
              first: _numField(_manualCarbs, '${l10n.nutritionCarbs} (g)'),
              second: _numField(_manualFat, '${l10n.nutritionFat} (g)'),
            ),
            FieldPair(
              first: _numField(_manualFiber, '${l10n.nutritionFiber} (g)'),
              second: _numField(_manualSugar, '${l10n.nutritionSugar} (g)'),
            ),
            FieldPair(
              first: _numField(_manualSatFat, '${l10n.nutritionSaturatedFat} (g)'),
              second: _numField(_manualSodium, '${l10n.nutritionSodium} (mg)'),
            ),
            _numField(_manualCholesterol, '${l10n.nutritionCholesterol} (mg)'),
          ]),
        ],
      ],
    );
  }

  TextField _numField(TextEditingController c, String label) => TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label),
        onChanged: (_) => setState(() {}),
      );

  Widget _heading(String label) => Padding(
        padding: const EdgeInsets.only(top: AppSpace.sm, bottom: AppSpace.xs),
        child: SectionHeader.title(label: label),
      );

  Widget _foodRow(AppLocalizations l10n, FoodEntry e) => _addRow(
        l10n,
        name: e.itemName,
        kcal: e.calories,
        isEstimate: e.isEstimate,
        onAdd: () => _logRecent(e),
      );

  Widget _addRow(
    AppLocalizations l10n, {
    required String name,
    required VoidCallback onAdd,
    String? detail,
    String? savedMeal,
    double? kcal,
    bool isEstimate = false,
    VoidCallback? onDelete,
  }) {
    final action = l10n.nutritionAddUsual(
        name, savedMeal ?? _slotLabel(l10n, _mealSlot));
    final facts = [
      ?savedMeal,
      if (detail != null && detail.isNotEmpty) detail,
      if (kcal != null) l10n.historyKcal(kcal.round()),
    ].join(' · ');
    return ListCard.row(
      title: name,
      titleMaxLines: foodNameLines(context),
      badge: isEstimate ? const FoodEstimateBadge() : null,
      subtitle: facts.isEmpty ? null : facts,
      semanticHint: action,
      onTap: onAdd,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onDelete != null)
            IconButton(
              tooltip: l10n.platePhotoRemoveItem(name),
              icon: const Icon(Icons.delete_outline),
              onPressed: _saving ? null : onDelete,
            ),
          // The row itself says and does the same.
          ExcludeSemantics(
            child: IconButton(
              tooltip: action,
              icon: const Icon(Icons.add),
              color: Theme.of(context).colorScheme.primary,
              onPressed: onAdd,
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceTag extends StatelessWidget {
  final FoodSource source;
  final AppLocalizations l10n;
  const _SourceTag({required this.source, required this.l10n});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isUsda = source == FoodSource.usda;
    final label =
        isUsda ? l10n.nutritionSourceUsda : l10n.nutritionSourceOff;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isUsda
            ? scheme.primaryContainer
            : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: isUsda
                  ? scheme.onPrimaryContainer
                  : scheme.onSurfaceVariant,
            ),
      ),
    );
  }
}

const double _minPortion = 0.1;
const double _maxPortion = 10000;

class _PortionDialog extends StatefulWidget {
  final FoodSearchResult result;
  const _PortionDialog({required this.result});

  @override
  State<_PortionDialog> createState() => _PortionDialogState();
}

class _PortionDialogState extends State<_PortionDialog> {
  final _grams = TextEditingController.fromValue(const TextEditingValue(
    text: '100',
    selection: TextSelection(baseOffset: 0, extentOffset: 3),
  ));

  @override
  void dispose() {
    _grams.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final typed = parseTypedDecimal(_grams.text);
    final grams = typed != null && typed >= _minPortion && typed <= _maxPortion
        ? typed
        : null;
    final m = scalePortion(widget.result, grams ?? 0);
    void add() => Navigator.of(context).pop(grams);
    return AlertDialog(
      scrollable: true,
      title: Text(widget.result.name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _grams,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: typedDecimalInputFormatters,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: l10n.nutritionPortionGrams,
              errorMaxLines: 4,
              errorText: grams != null
                  ? null
                  : l10n.prefsValueOutOfRange(formatTrimmed(_minPortion, tag),
                      formatInteger(_maxPortion, tag)),
            ),
            onChanged: (_) => setState(() {}),
            // Not onSubmitted, which closes the keyboard on a refused amount.
            onEditingComplete: grams == null ? () {} : add,
          ),
          const SizedBox(height: 12),
          Text([
            l10n.historyKcal(m.calories),
            '${l10n.nutritionProtein} ${m.proteinG} g',
            '${l10n.nutritionCarbs} ${m.carbsG} g',
            '${l10n.nutritionFat} ${m.fatG} g',
          ].join(' · ')),
          if (_extendedLine(l10n, m) case final line?) ...[
            const SizedBox(height: 6),
            Text(
              line,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.onSurface),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.nutritionCancel),
        ),
        FilledButton(
          onPressed: grams == null ? null : add,
          child: Text(l10n.nutritionAdd),
        ),
      ],
    );
  }

  /// The extended-nutrients preview line for the present fields, or null when
  /// none of the five are carried (so the dialog stays compact). Grams for
  /// fibre / sugar / saturated fat; milligrams for sodium / cholesterol.
  String? _extendedLine(AppLocalizations l10n, FoodMacros m) {
    final parts = <String>[
      if (m.fiberG != null) '${l10n.nutritionFiber} ${m.fiberG} g',
      if (m.sugarG != null) '${l10n.nutritionSugar} ${m.sugarG} g',
      if (m.saturatedFatG != null) '${l10n.nutritionSaturatedFat} ${m.saturatedFatG} g',
      if (m.sodiumMg != null) '${l10n.nutritionSodium} ${m.sodiumMg} mg',
      if (m.cholesterolMg != null) '${l10n.nutritionCholesterol} ${m.cholesterolMg} mg',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

/// Full-screen camera barcode scanner. Pops the first detected code (the raw
/// string — the caller normalises + looks it up), or null on a back-out.
/// Camera-permission denial surfaces an inline message + Open-settings
/// affordance instead of a black frame, and is wrapped so it can't crash the
/// composer that pushed it.
class _BarcodeScanScreen extends StatefulWidget {
  const _BarcodeScanScreen();

  @override
  State<_BarcodeScanScreen> createState() => _BarcodeScanScreenState();
}

class _BarcodeScanScreenState extends State<_BarcodeScanScreen> {
  final _controller = MobileScannerController(
    formats: const [
      BarcodeFormat.ean13,
      BarcodeFormat.ean8,
      BarcodeFormat.upcA,
      BarcodeFormat.upcE,
    ],
  );
  bool _handled = false;
  bool _permissionDenied = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    final raw = capture.barcodes
        .map((b) => b.rawValue)
        .firstWhere((v) => v != null && v.isNotEmpty, orElse: () => null);
    if (raw == null) return;
    _handled = true;
    Navigator.of(context).pop(raw);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return BarcodeScanView(
      permissionDenied: _permissionDenied,
      camera: MobileScanner(
        controller: _controller,
        onDetect: _onDetect,
        errorBuilder: (context, error) {
          if (error.errorCode == MobileScannerErrorCode.permissionDenied &&
              !_permissionDenied) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) setState(() => _permissionDenied = true);
            });
          }
          return _PermissionDeniedBody(l10n: l10n);
        },
      ),
    );
  }
}

/// The scanner page around its [camera]. The camera fills the whole screen,
/// under the status bar and the navigation bar, and the controls over it
/// keep clear of both: the back button and the title (which wraps, as no app
/// bar title can at a large text size) sit below the status bar, the hint
/// above the nav bar. Separate from the scanner's state so the layout can be
/// pumped without a camera, which a widget test has no platform for.
class BarcodeScanView extends StatelessWidget {
  final Widget camera;
  final bool permissionDenied;
  const BarcodeScanView({
    super.key,
    required this.camera,
    this.permissionDenied = false,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final title = l10n.nutritionScanBarcode;
    final darkTheme = Theme.of(context).brightness == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: permissionDenied && !darkTheme
          ? SystemUiOverlayStyle.dark
          : SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: permissionDenied ? null : Colors.black,
        body: permissionDenied
            ? Column(
                children: [
                  _ScanTopBar(title: title),
                  Expanded(
                    child: SafeArea(
                      top: false,
                      child: LayoutBuilder(
                        builder: (context, constraints) =>
                            SingleChildScrollView(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                                minHeight: constraints.maxHeight),
                            child: _PermissionDeniedBody(l10n: l10n),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : Stack(
                children: [
                  Positioned.fill(child: camera),
                  // One column over the camera, so a title and a hint that
                  // wrap at a large text size stack rather than overlap, and
                  // scroll on a screen too short for both.
                  Positioned.fill(
                    child: LayoutBuilder(
                      builder: (context, box) => SingleChildScrollView(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: box.maxHeight),
                          child: IntrinsicHeight(
                            child: Column(
                              children: [
                                _ScanTopBar(title: title, overCamera: true),
                                const Spacer(),
                                SafeArea(
                                  top: false,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                        16, 16, 16, 32),
                                    child: Container(
                                      key: const Key('barcode-scan-hint'),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 16, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: Colors.black54,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        l10n.nutritionScanHint,
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                            color: Colors.white),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// The scanner's back button and title, below the status bar. Over the
/// camera it is white on a scrim the preview shows through.
class _ScanTopBar extends StatelessWidget {
  final String title;
  final bool overCamera;
  const _ScanTopBar({required this.title, this.overCamera = false});

  @override
  Widget build(BuildContext context) {
    final foreground = overCamera ? Colors.white : null;
    return ColoredBox(
      key: const Key('barcode-scan-top-bar'),
      color: overCamera ? Colors.black54 : Colors.transparent,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
          child: Row(
            children: [
              BackButton(color: foreground),
              const SizedBox(width: 8),
              Expanded(
                child: PageHeading(
                  title,
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(color: foreground),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionDeniedBody extends StatelessWidget {
  final AppLocalizations l10n;
  const _PermissionDeniedBody({required this.l10n});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.no_photography, size: 40),
            const SizedBox(height: 12),
            Text(
              l10n.nutritionScanPermissionDenied,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: openAppSettings,
              icon: const Icon(Icons.settings),
              label: Text(l10n.nutritionScanOpenSettings),
            ),
          ],
        ),
      ),
    );
  }
}
