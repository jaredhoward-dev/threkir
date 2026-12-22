@Tags(['tz'])
library;

import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show FoodLogRow;
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_android/diary_day.dart';
import 'package:mobile_android/local_food_store.dart';
import 'package:mobile_android/nutrition_day_range.dart';
import 'package:mobile_android/nutrition_targets.dart';

const _week = (from: '2026-08-10', to: '2026-08-16');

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

  /// While set, a food read waits here and then answers what the account held
  /// when it was asked.
  Completer<void>? hold;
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
    return answer;
  }

  Future<List<ActivityRow>> readActivities({
    required DateTime from,
    required DateTime to,
  }) async {
    activityReads.add(_span(from, to));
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
        await store.createLocal(startedAt: DateTime(2026, 8, 13, 9), itemName: 'a');
    await store.syncWithServer(api);
    api.hold!.complete();
    await reading;
    expect(storedIds(), [before.id]);
  });

  test('food waiting when the read goes out and sent during it is kept',
      () async {
    final waiting =
        await store.createLocal(startedAt: DateTime(2026, 8, 13, 9), itemName: 'a');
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

  test('food deleted elsewhere goes on the next read', () async {
    api.food = [_food('oats', DateTime(2026, 8, 13, 8))];
    await range.show(_week);
    api.food = [];
    await range.refresh();
    expect(storedIds(), isEmpty);
  });

  test('adding a food asks for nothing and answers for no day', () async {
    await range.show(_week);
    await store.createLocal(startedAt: DateTime(2026, 8, 5, 9), itemName: 'a');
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
}
