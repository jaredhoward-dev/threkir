@Tags(['tz'])
library;

import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show FoodLogRow, serialiseStoreWrite;
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_android/diary_day.dart';
import 'package:mobile_android/local_food_store.dart';
import 'package:mobile_android/nutrition_day_range.dart';
import 'package:mobile_android/nutrition_targets.dart';
import 'package:mobile_android/offline_sync_store.dart' show SyncState, kMaxAskedRows;

const _week = (from: '2026-08-10', to: '2026-08-16');

/// The 7 days ending today.
const _viewed = (from: '2026-08-07', to: '2026-08-13');

/// 10 km at 70 kg.
const _runKcal = 725;

NutritionTargets _targets(int base) => NutritionTargets(
      calories: base,
      baseCalories: base,
      exerciseKcal: 0,
      proteinG: 0,
      carbsG: 0,
      fatG: 0,
    );

FoodLogRow _food(String id, DateTime at) => FoodLogRow(
      id: id,
      userId: 'u1',
      itemName: id,
      isPublic: false,
      isEstimate: false,
      loggedByConnector: false,
      startedAt: at,
      createdAt: at,
      lastModifiedAt: at,
    );

ActivityRow _run(DateTime at) => ActivityRow(
      id: 'run-$at',
      kind: ActivityRow.kindRun,
      startedAt: at,
      summary: const {'distance_m': 10000},
    );

List<T> _page<T>(
  List<T> rows,
  DateTime Function(T) at,
  DateTime from,
  DateTime to,
) =>
    (rows
            .where((r) => !at(r).isBefore(from) && at(r).isBefore(to))
            .toList()
          ..sort((a, b) => at(b).compareTo(at(a))))
        .take(1000)
        .toList();

class _Api extends ApiClient {
  String? uid = 'u1';
  List<FoodLogRow> food = [];
  List<ActivityRow> activities = [];
  bool failFood = false;
  bool failActivities = false;

  /// A food read that covers one of these days fails.
  final failDays = <String>{};

  /// While set, a food read waits here and then answers what the account held
  /// when it was asked.
  Completer<void>? hold;
  Completer<void>? holdActivities;
  final foodReads = <String>[];
  final activityReads = <String>[];

  static String _span(DateTime from, DateTime to) =>
      '${isoDateOf(from)}..${isoDateOf(to.subtract(const Duration(minutes: 1)))}';

  @override
  String? get userId => uid;

  @override
  Future<List<FoodLogRow>> fetchFoodLog({
    required DateTime from,
    required DateTime to,
  }) async {
    foodReads.add(_span(from, to));
    if (failFood) throw StateError('offline');
    final answer = _page(food, (r) => r.startedAt, from, to);
    await hold?.future;
    if (failDays.any((d) => isWithinWindow('${d}T12:00', DiaryWindow(from, to)))) {
      throw StateError('offline');
    }
    return answer;
  }

  /// Each read by id, and what it waits for or fails with.
  final idReads = <List<String>>[];
  Completer<void>? holdIds;
  bool failIds = false;

  @override
  Future<List<FoodLogRow>> fetchFoodLogByIds(List<String> ids) async {
    idReads.add(ids);
    final answer = [for (final r in food) if (ids.contains(r.id)) r];
    await holdIds?.future;
    if (failIds) throw StateError('offline');
    return answer;
  }

  Future<List<ActivityRow>> readActivities({
    required DateTime from,
    required DateTime to,
  }) async {
    activityReads.add(_span(from, to));
    await holdActivities?.future;
    if (failActivities) throw StateError('offline');
    return _page(activities, (r) => r.startedAt, from, to);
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
    bool isPublic = false,
    bool isEstimate = false,
    String? productRef,
    DateTime? lastModifiedAt,
  }) async {
    final row = _food(id!, startedAt);
    food = [...food, row];
    return row;
  }

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteFoodLog(String id) async {
    food = [for (final r in food) if (r.id != id) r];
  }
}

void main() {
  late Directory dir;
  late LocalFoodStore store;
  late _Api api;
  late DateTime now;
  late NutritionDayRange range;
  var disposed = false;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('nutrition_day_range');
    store = LocalFoodStore();
    await store.init(overrideDirectory: dir);
    api = _Api();
    now = DateTime(2026, 8, 13, 14);
    disposed = false;
    range = NutritionDayRange(
      api: () => api,
      store: store,
      readActivities: (_, {required from, required to}) =>
          api.readActivities(from: from, to: to),
      now: () => now,
    );
  });

  tearDown(() async {
    if (!disposed) range.dispose();
    await store.debugWritesSettled();
    dir.deleteSync(recursive: true);
  });

  List<String> storedIds() =>
      [for (final r in store.rows) r['id'] as String]..sort();

  test('a week is one food read and one exercise read, ending tomorrow',
      () async {
    api.food = [_food('oats', DateTime(2026, 8, 11, 8))];
    await range.show(_week);
    expect(api.foodReads, ['2026-08-10..2026-08-14']);
    expect(api.activityReads, ['2026-08-10..2026-08-14']);
    expect(range.knownDays, trailingDates('2026-08-14', 5).toSet());
    expect(storedIds(), ['oats']);
  });

  test('a range past tomorrow asks nothing', () async {
    await range.show((from: '2026-08-17', to: '2026-08-23'));
    expect(api.foodReads, isEmpty);
    expect(range.knownDays, isEmpty);
  });

  test('a repeated range is not read again, a wider one reads what it lacks',
      () async {
    await range.show(_week);
    await range.show(_week);
    expect(api.foodReads, hasLength(1));
    await range.show((from: '2026-08-01', to: '2026-08-31'));
    expect(api.foodReads.skip(1), ['2026-08-01..2026-08-09']);
    expect(api.activityReads.skip(1), ['2026-08-01..2026-08-09']);
  });

  test('a day being read is not asked for twice', () async {
    api.hold = Completer();
    final first = range.show(_week);
    final again = range.show(_week);
    final month = range.show((from: '2026-08-01', to: '2026-08-31'));
    api.hold!.complete();
    await Future.wait([first, again, month]);
    expect(api.foodReads, ['2026-08-10..2026-08-14', '2026-08-01..2026-08-09']);
    expect(range.knownDays, trailingDates('2026-08-14', 14).toSet());
  });

  test('a failed food read leaves its days unknown and can be tried again',
      () async {
    api.failFood = true;
    await range.show(_week);
    expect(range.knownDays, isEmpty);
    expect(api.activityReads, hasLength(1));
    api.failFood = false;
    await range.show(_week);
    expect(range.knownDays, contains('2026-08-13'));
    expect(api.activityReads, hasLength(1),
        reason: 'the exercise had been answered');
  });

  test("a goal is the base plus that day's exercise, whichever lands first",
      () async {
    api.activities = [_run(DateTime(2026, 8, 11, 7))];
    await range.show(_week);
    expect(range.goals, isEmpty, reason: 'no base target yet');
    range.setTargets(_targets(2000), weightKg: 70);
    expect(range.goals['2026-08-11'], 2000 + _runKcal);
    expect(range.goals['2026-08-12'], 2000);
    range.setTargets(_targets(2200), weightKg: 70);
    expect(range.goals['2026-08-11'], 2200 + _runKcal);
    expect(api.activityReads, hasLength(1));
    range.setTargets(null, weightKg: null);
    expect(range.goals, isEmpty);
  });

  test('the same targets again tell nobody', () {
    var told = 0;
    range.addListener(() => told++);
    range.setTargets(_targets(2000), weightKg: 70);
    range.setTargets(_targets(2000), weightKg: 70);
    expect(told, 1);
  });

  test('days whose exercise could not be read are known but have no goal',
      () async {
    range.setTargets(_targets(2000), weightKg: 70);
    api.failActivities = true;
    await range.show(_week);
    expect(range.knownDays, contains('2026-08-12'));
    expect(range.goals, isEmpty);
    api.failActivities = false;
    await range.show(_week);
    expect(range.goals['2026-08-12'], 2000);
    expect(api.foodReads, hasLength(1));
  });

  test('the usual foods read covers 28 days of food and no exercise',
      () async {
    await range.loadUsualFoodDays();
    expect(api.foodReads, ['2026-07-17..2026-08-13']);
    expect(api.activityReads, isEmpty);
    await range.loadUsualFoodDays();
    expect(api.foodReads, hasLength(1));
  });

  test('a read that hits the row limit asks again for the days it cut off',
      () async {
    api.food = [
      for (var i = 0; i < 1000; i++)
        _food('new$i', DateTime(2026, 8, 12, 0, 0, i)),
      _food('cut', DateTime(2026, 8, 11, 7)),
      for (var i = 0; i < 5; i++) _food('top$i', DateTime(2026, 8, 13, 8, i)),
    ];
    await range.show(_week);
    expect(api.foodReads, ['2026-08-10..2026-08-14', '2026-08-10..2026-08-12']);
    expect(range.knownDays, {'2026-08-13', '2026-08-14'},
        reason: 'the 12th alone fills a read, so nothing up to it is answered');
    api.food.removeWhere((r) => r.id == 'new0');
    await range.show(_week);
    expect(range.knownDays, containsAll(['2026-08-10', '2026-08-12']));
    expect(storedIds(), contains('cut'));
  });

  test('an answer for the account that left is dropped, targets included',
      () async {
    range.setTargets(_targets(2000), weightKg: 70);
    api.food = [_food('theirs', DateTime(2026, 8, 11, 8))];
    api.hold = Completer();
    final old = range.show(_week);
    api.uid = 'u2';
    api.food = [];
    final held = api.hold!;
    api.hold = null;
    await range.reset();
    expect(api.foodReads, hasLength(2), reason: 'read again for the new one');
    held.complete();
    await old;
    expect(storedIds(), isEmpty);
    expect(range.goals, isEmpty);
    expect(range.knownDays, contains('2026-08-11'));
  });

  test('a user change is noticed before reset is called', () async {
    range.setTargets(_targets(2000), weightKg: 70);
    await range.show(_week);
    api.uid = 'u2';
    expect(range.knownDays, isEmpty);
    expect(range.goals, isEmpty);
    await range.show(_week);
    expect(api.foodReads, hasLength(2));
    expect(range.goals, isEmpty);
  });

  test('signed out, the days asked for are known and nothing is read',
      () async {
    api.uid = null;
    await range.reset();
    await range.show(_week);
    expect(api.foodReads, isEmpty);
    expect(api.activityReads, isEmpty);
    expect(range.knownDays, trailingDates('2026-08-14', 5).toSet());
    expect(range.goals, isEmpty);
    api.uid = 'u1';
    await range.reset();
    expect(api.foodReads, ['2026-08-10..2026-08-14']);
  });

  test('food logged and sent while a read is out is kept', () async {
    api.hold = Completer();
    final reading = range.show(_week);
    final before =
        await store.createLocal(mark: store.accountMark(), startedAt: DateTime(2026, 8, 13, 9), itemName: 'a');
    await store.syncWithServer(api);
    api.hold!.complete();
    await reading;
    expect(storedIds(), [before.id]);
  });

  test('food waiting when the read goes out and sent during it is kept',
      () async {
    final waiting =
        await store.createLocal(mark: store.accountMark(), startedAt: DateTime(2026, 8, 13, 9), itemName: 'a');
    api.hold = Completer();
    final reading = range.show(_week);
    await store.syncWithServer(api);
    api.hold!.complete();
    await reading;
    expect(storedIds(), [waiting.id]);
  });

  test('food deleted while a read is out does not come back', () async {
    api.food = [_food('oats', DateTime(2026, 8, 13, 8))];
    await range.show(_week);
    api.hold = Completer();
    final reading = range.refresh();
    await store.deleteLocal('oats');
    await store.syncWithServer(api);
    api.hold!.complete();
    await reading;
    expect(storedIds(), isEmpty);
  });

  test('a week that answers after newer reads of the store is still filled',
      () async {
    api.food = [_food('oats', DateTime(2026, 8, 13, 8))];
    api.hold = Completer();
    final reading = range.show(_week);
    await store.refreshWith(() async => [_food('soup', now).toJson()],
        (rows) => store.replaceFromServer(rows, fetchLimit: 1));
    await store.refreshWith(
        () async => [_food('old', DateTime(2026, 5, 1)).toJson()],
        (rows) => store.replaceFromServer(rows,
            windowStart: DateTime(2026, 5, 1), windowEnd: DateTime(2026, 5, 2)),
        partial: true);
    api.hold!.complete();
    await reading;
    expect(storedIds(), ['oats', 'old', 'soup']);
  });

  test('a load queued ahead of the answer does not undo it', () async {
    api.food = [_food('oats', DateTime(2026, 8, 13, 8))];
    final gate = Completer<void>();
    final busy = serialiseStoreWrite(dir.path, () => gate.future);
    final load = store.loadAll();
    final reading = range.show(_week);
    await pumpEventQueue();
    gate.complete();
    await Future.wait([busy, load, reading]);
    expect(storedIds(), ['oats']);
  });

  test('food sent while the answer waits its turn is kept', () async {
    final made = await store.createLocal(
        mark: store.accountMark(),
        startedAt: DateTime(2026, 8, 13, 9), itemName: 'a');
    final gate = Completer<void>();
    final sent = serialiseStoreWrite(dir.path, () async {
      await gate.future;
      await store.persist(store.asSynced(store.rowsById[made.id]!));
    });
    final reading = range.show(_week);
    await pumpEventQueue();
    gate.complete();
    await Future.wait([sent, reading]);
    expect(storedIds(), [made.id]);
  });

  test('an answer the store was emptied under leaves its days unknown',
      () async {
    api.food = [_food('oats', DateTime(2026, 8, 13, 8))];
    final gate = Completer<void>();
    final busy = serialiseStoreWrite(dir.path, () => gate.future);
    final wipe = store.clear();
    final reading = range.view(_week);
    await pumpEventQueue();
    gate.complete();
    await Future.wait([busy, wipe]);
    expect(await reading, isFalse);
    expect(storedIds(), isEmpty);
    expect(range.knownDays, isEmpty);
  });

  test('food deleted elsewhere goes on the next read', () async {
    api.food = [_food('oats', DateTime(2026, 8, 13, 8))];
    await range.show(_week);
    api.food = [];
    await range.refresh();
    expect(storedIds(), isEmpty);
  });

  // Decisions § 3659.
  group('an entry the days read no longer hold', () {
    final tuesday = DateTime(2026, 8, 11, 8);
    final july = DateTime(2026, 7, 2, 8);

    List<String> on(DateTime at) {
      final day = diaryWindow(isoDateOf(at))!;
      return [
        for (final r in store.entriesForRange(day.start, day.end))
          r['id'] as String,
      ]..sort();
    }

    /// A move or an edit made elsewhere, after what the phone has.
    FoodLogRow dated(String id, DateTime at, {DateTime? changed}) =>
        FoodLogRow.fromJson({
          ..._food(id, at).toJson(),
          'last_modified_at':
              (changed ?? DateTime(2026, 8, 13, 12)).toUtc().toIso8601String(),
        });

    setUp(() async {
      api.food = [
        for (final id in ['stays', 'moved', 'deleted']) _food(id, tuesday),
      ];
      await range.show(_week);
      expect(api.idReads, isEmpty, reason: 'nothing was missing');
      api.food = [_food('stays', tuesday), dated('moved', july)];
    });

    test('is kept on its new day when it moved, and goes when deleted',
        () async {
      expect(await range.refresh(), isTrue);
      expect(on(tuesday), ['stays']);
      expect(on(july), ['moved']);
      expect(storedIds(), ['moved', 'stays']);
      expect(api.idReads.single, unorderedEquals(['moved', 'deleted']));
      expect(range.knownDays, isNot(contains('2026-07-02')),
          reason: 'one entry of a day is not the day');
      await range.refresh();
      expect(api.idReads, hasLength(1), reason: 'nothing is missing now');
    });

    test('stays where it was when it could not be asked about', () async {
      api.failIds = true;
      expect(await range.refresh(), isTrue, reason: 'the days were read');
      expect(on(tuesday), ['deleted', 'moved', 'stays']);
      api.failIds = false;
      await range.refresh();
      expect(on(tuesday), ['stays']);
      expect(on(july), ['moved']);
    });

    test('moves though this phone\'s clock runs ahead of the server\'s', () async {
      final own = store.rowsById['moved']!;
      await store.persist(StoredFood(
        row: own.row,
        syncState: SyncState.synced,
        lastModifiedAt: DateTime(2026, 8, 13, 13),
      ));
      await range.refresh();
      expect(on(tuesday), ['stays']);
      expect(on(july), ['moved']);
    });

    test('is not asked about while this phone has work on it to send',
        () async {
      await store.updateLocal('moved', itemName: 'Mine');
      await store.deleteLocal('deleted');
      await range.refresh();
      expect(api.idReads, isEmpty);
      expect(store.rowsById['moved']!.row['item_name'], 'Mine');
      expect(store.rowsById['deleted']!.syncState, SyncState.pendingDelete);
    });

    test('keeps an edit made while it was asked about', () async {
      api.holdIds = Completer();
      final reading = range.refresh();
      while (api.idReads.isEmpty) {
        await pumpEventQueue();
      }
      await store.updateLocal('deleted', itemName: 'Mine');
      api.holdIds!.complete();
      await reading;
      expect(store.rowsById['deleted']!.row['item_name'], 'Mine');
      expect(on(july), ['moved']);
    });

    test('does not come back when it is deleted while it was asked about',
        () async {
      api.holdIds = Completer();
      final reading = range.refresh();
      while (api.idReads.isEmpty) {
        await pumpEventQueue();
      }
      await store.deleteLocal('moved');
      await store.syncWithServer(api);
      api.holdIds!.complete();
      await reading;
      expect(storedIds(), ['stays']);
    });

    test('is not asked about for the account signed in since', () async {
      api.hold = Completer();
      final reading = range.refresh();
      api.uid = 'u2';
      api.hold!.complete();
      await reading;
      expect(api.idReads, isEmpty);
      // The store is emptied by the sign-out, not by this answer.
      expect(storedIds(), ['deleted', 'moved', 'stays']);
    });

    test('waits its turn when very many are missing at once', () async {
      api.food = [for (var i = 0; i < 250; i++) _food('f$i', tuesday)];
      await range.refresh();
      api.idReads.clear();
      api.food = [];
      await range.refresh();
      expect(api.idReads.single, hasLength(kMaxAskedRows));
      expect(on(tuesday), hasLength(50));
      await range.refresh();
      expect(on(tuesday), isEmpty);
    });
  });

  test('adding a food asks for nothing and answers for no day', () async {
    await range.show(_week);
    await store.createLocal(mark: store.accountMark(), startedAt: DateTime(2026, 8, 5, 9), itemName: 'a');
    expect(range.knownDays, isNot(contains('2026-08-05')));
    expect(api.foodReads, hasLength(1));
  });

  test('a refresh keeps the shown answers until new ones land', () async {
    range.setTargets(_targets(2000), weightKg: 70);
    await range.show((from: '2026-08-03', to: '2026-08-09'));
    await range.show(_week);
    api.activities = [_run(DateTime(2026, 8, 13, 13))];
    api.failFood = true;
    final reading = range.refresh();
    expect(range.knownDays, trailingDates('2026-08-14', 5).toSet());
    expect(range.goals['2026-08-13'], 2000);
    await reading;
    expect(range.knownDays, contains('2026-08-13'));
    expect(range.goals['2026-08-13'], 2000 + _runKcal);
    api.failFood = false;
    await range.show((from: '2026-08-03', to: '2026-08-09'));
    expect(api.foodReads.last, '2026-08-03..2026-08-09');
  });

  test('a refresh after midnight reaches the day that has come into range',
      () async {
    await range.show(_week);
    expect(range.knownDays, isNot(contains('2026-08-15')));
    now = DateTime(2026, 8, 14, 0, 0, 1);
    await range.refresh();
    expect(range.knownDays, contains('2026-08-15'));
  });

  test('a clock change neither drops a day nor moves a late meal', () async {
    now = DateTime(2026, 11, 20, 12);
    range.setTargets(_targets(2000), weightKg: 70);
    for (final (from, to, days) in const [
      ('2026-03-01', '2026-03-31', 31),
      ('2026-10-20', '2026-11-08', 20),
    ]) {
      api.activities = [
        for (final day in trailingDates(to, days))
          _run(diaryWindow(day)!.end.subtract(const Duration(minutes: 30))),
      ];
      await range.show((from: from, to: to));
      expect(api.foodReads.last, '$from..$to');
      for (final day in trailingDates(to, days)) {
        expect(range.knownDays, contains(day));
        expect(range.goals[day], 2000 + _runKcal, reason: day);
      }
    }
    expect(api.foodReads, hasLength(2));
  });

  test('disposed mid-read, the answer is dropped without an error', () async {
    api.food = [_food('oats', DateTime(2026, 8, 13, 8))];
    api.hold = Completer();
    final reading = range.show(_week);
    range.dispose();
    disposed = true;
    api.hold!.complete();
    await reading;
    expect(storedIds(), isEmpty);
    await range.show(_week);
    expect(api.foodReads, hasLength(1));
  });

  test('a range that names no days asks nothing', () async {
    await range.show((from: '2026-08-16', to: '2026-08-10'));
    await range.show((from: 'x', to: '2026-08-10'));
    expect(api.foodReads, isEmpty);
  });

  test('a day is loading from the ask to the answer, whatever that is',
      () async {
    final told = <bool>[];
    range.addListener(() => told.add(range.isLoading('2026-08-11')));
    api.hold = Completer();
    var reading = range.show(_week);
    expect(range.isLoading('2026-08-11'), isTrue);
    expect(range.isLoading('2026-08-15'), isFalse, reason: 'not asked for');
    api.hold!.complete();
    await reading;
    expect(range.isLoading('2026-08-11'), isFalse);
    expect(told.first, isTrue);
    expect(told.last, isFalse);

    told.clear();
    api.hold = Completer();
    api.failDays.add('2026-08-11');
    reading = range.refresh();
    expect(range.isLoading('2026-08-11'), isTrue);
    api.hold!.complete();
    await reading;
    expect(range.isLoading('2026-08-11'), isFalse);
    expect(told.last, isFalse);
  });

  test('a reset stops the last account\'s read counting as loading', () async {
    api.hold = Completer();
    final old = range.view(_viewed);
    api.uid = null;
    await range.reset();
    expect(range.isLoading('2026-08-11'), isFalse);
    api.hold!.complete();
    await old;
    expect(range.isLoading('2026-08-11'), isFalse);
  });

  test('a view answers whether its food was read, and again reads it again',
      () async {
    expect(await range.view(_viewed), isTrue);
    expect(await range.view(_viewed), isTrue);
    expect(api.foodReads, hasLength(1));
    expect(await range.view(_viewed, again: true), isTrue);
    expect(api.foodReads, hasLength(2));
    api.failFood = true;
    expect(await range.view(_viewed, again: true), isFalse);
    expect(range.knownDays, contains('2026-08-11'),
        reason: 'the earlier answer stands');
  });

  test('a view is answered without its exercise', () async {
    api.holdActivities = Completer();
    expect(await range.view(_viewed), isTrue);
    api.failActivities = true;
    api.holdActivities!.complete();
    await range.show(_week);
    expect(await range.view(_viewed, again: true), isTrue);
  });

  for (final fails in [false, true]) {
    test('a view waits for a read of its days already out and '
        '${fails ? 'fails' : 'succeeds'} with it', () async {
      api.hold = Completer();
      if (fails) api.failDays.add('2026-08-11');
      final showing = range.show((from: '2026-08-01', to: '2026-08-31'));
      bool? read;
      final viewing = range.view(_viewed).then((ok) => read = ok);
      await pumpEventQueue();
      expect(read, isNull, reason: 'the read is still out');
      expect(api.foodReads, hasLength(1), reason: 'not asked for twice');
      api.hold!.complete();
      await Future.wait([showing, viewing]);
      expect(read, !fails);
    });
  }

  test("the picker's days neither delay a view nor fail it", () async {
    await range.view(_viewed);
    api.hold = Completer();
    final showing = range.show((from: '2026-07-01', to: '2026-07-31'));
    api.failDays.add('2026-07-15');
    expect(await range.view(_viewed), isTrue, reason: 'their read is still out');
    api.hold!.complete();
    await showing;
    expect(range.knownDays, isNot(contains('2026-07-15')));
    expect(await range.view(_viewed, again: true), isTrue);
    expect(api.foodReads.where((r) => r.startsWith('2026-07-01')),
        hasLength(greaterThan(1)),
        reason: "the picker's days were asked for again too");
  });

  test('viewed and shown days are both kept and refreshed, shared ones once',
      () async {
    await range.view(_viewed);
    await range.show(_week);
    expect(api.foodReads, ['2026-08-07..2026-08-13', '2026-08-14..2026-08-14']);
    api.foodReads.clear();
    expect(await range.refresh(), isTrue);
    expect(api.foodReads, ['2026-08-07..2026-08-13', '2026-08-14..2026-08-14']);
    expect(range.knownDays, trailingDates('2026-08-14', 8).toSet());
    for (final day in ['2026-08-08', '2026-08-14']) {
      api.failDays
        ..clear()
        ..add(day);
      expect(await range.refresh(), isFalse, reason: day);
    }
    api.failDays.clear();
    api.failActivities = true;
    expect(await range.refresh(), isTrue, reason: 'only exercise failed');
  });

  test('a changed workout re-reads only its days on show, after a read already '
      'out, and is forgotten elsewhere', () async {
    await range.show((from: '2026-08-03', to: '2026-08-09'));
    api.activityReads.clear();
    api.holdActivities = Completer();
    final showing = range.show(_week);
    final again = range.rereadExercise({'2026-08-04', '2026-08-12'});
    await pumpEventQueue();
    expect(api.activityReads, ['2026-08-10..2026-08-14']);
    api.foodReads.clear();
    api.holdActivities!.complete();
    await showing;
    expect(await again, isTrue);
    expect(api.activityReads,
        ['2026-08-10..2026-08-14', '2026-08-12..2026-08-12']);

    api.activities = [_run(DateTime(2026, 8, 12, 7))];
    await range.rereadExercise({'2026-08-12'});
    expect(range.exerciseOf('2026-08-12', weightKg: 70),
        (minutes: 0, kcal: _runKcal));
    expect(range.exerciseOf('2026-08-13', weightKg: 70), (minutes: 0, kcal: 0));
    expect(range.exerciseOf('2026-08-04', weightKg: 70), isNull);
    expect(api.foodReads, isEmpty);

    api.failActivities = true;
    expect(await range.rereadExercise({'2026-08-12'}), isFalse);
    expect(range.exerciseOf('2026-08-12', weightKg: 70)?.kcal, _runKcal);
  });

  test('the usual foods are read once, and again after a failure', () async {
    api.failFood = true;
    await range.loadUsualFoodDays(endingOn: '2026-07-10');
    expect(api.foodReads, ['2026-06-13..2026-07-10']);
    api.failFood = false;
    await range.loadUsualFoodDays(endingOn: '2026-07-10');
    expect(api.foodReads.skip(1), ['2026-06-13..2026-07-10']);
    await range.loadUsualFoodDays(endingOn: '2026-07-10');
    expect(api.foodReads, hasLength(2));
    // A refresh forgets days no longer on the page; these are not asked again.
    await range.view(_viewed, again: true);
    api.foodReads.clear();
    await range.loadUsualFoodDays(endingOn: '2026-07-10');
    expect(api.foodReads, isEmpty);
    await range.loadUsualFoodDays(endingOn: '2026-07-12');
    expect(api.foodReads, ['2026-07-11..2026-07-12']);
  });

  test('the usual foods are read again for another account', () async {
    await range.loadUsualFoodDays();
    api.uid = 'u2';
    await range.loadUsualFoodDays();
    expect(api.foodReads, hasLength(2));
    // One left in flight by the last account does not count for the next.
    api.uid = 'u3';
    api.hold = Completer();
    final old = range.loadUsualFoodDays();
    api.uid = 'u4';
    await range.reset();
    api.hold!.complete();
    api.hold = null;
    await old;
    api.foodReads.clear();
    await range.loadUsualFoodDays();
    expect(api.foodReads, ['2026-07-17..2026-08-13']);
  });
}
