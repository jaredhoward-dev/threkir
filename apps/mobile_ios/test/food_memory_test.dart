@Tags(['tz'])
library;

import 'package:core_models/core_models.dart' show FoodEntry;
import 'package:flutter_test/flutter_test.dart';

import '../lib/food_memory.dart';

final _now = DateTime(2026, 11, 20, 12);

FoodEntry _food(
  String id,
  String name,
  DateTime? at, {
  String? slot = 'breakfast',
  double? calories = 100,
  String? productRef,
}) =>
    FoodEntry.fromRow({
      'id': id,
      'item_name': name,
      'started_at': at?.toUtc().toIso8601String() ?? '',
      'meal_slot': slot,
      'calories': calories,
      'product_ref': productRef,
    });

DateTime _day(int d, [int h = 8, int mi = 0]) => DateTime(2026, 11, d, h, mi);
List<String> _ids(List<FoodEntry> entries) => [for (final e in entries) e.id];

void main() {
  test('usualFoods ranks by count, then by most recent, and needs two logs',
      () {
    final rows = [
      _food('a1', 'Oats', _day(10)),
      _food('a2', 'Oats', _day(11)),
      _food('a3', 'Oats', _day(12)),
      _food('b1', 'Toast', _day(13)),
      _food('b2', 'Toast', _day(14)),
      _food('c1', 'Eggs', _day(15)),
      _food('c2', 'Eggs', _day(16)),
      _food('d1', 'Waffles', _day(19)),
    ];
    expect(_ids(usualFoods(rows, 'breakfast', _now)), ['a3', 'c2']);
    expect(_ids(usualFoods(rows, 'breakfast', _now, limit: 9)),
        ['a3', 'c2', 'b2']);
  });

  test('usualFoods counts only its own meal and returns the latest entry there',
      () {
    final rows = [
      _food('b1', 'Banana', _day(10), calories: 90),
      _food('b2', 'Banana', _day(11), calories: 120),
      _food('l1', 'Banana', _day(18), slot: 'lunch', calories: 200),
    ];
    final usual = usualFoods(rows, 'breakfast', _now);
    expect(_ids(usual), ['b2']);
    expect(usual.first.calories, 120);
    expect(usualFoods(rows, 'lunch', _now), isEmpty);
  });

  test('usualFoods reads an entry with no meal as a snack', () {
    final rows = [
      _food('n', 'Nuts', _day(10), slot: null),
      _food('s', 'Nuts', _day(11), slot: 'snack'),
    ];
    expect(_ids(usualFoods(rows, 'snack', _now)), ['s']);
    expect(usualFoods(rows, 'breakfast', _now), isEmpty);
  });

  test('usualFoods keeps to whole local days ending today, across a clock '
      'change', () {
    final at = DateTime(2026, 11, 3, 12);
    List<FoodEntry> twice(String id, DateTime when) =>
        [_food('${id}1', id, when), _food('${id}2', id, when)];
    final rows = [
      ...twice('first-day', DateTime(2026, 10, 7, 0, 30)),
      ...twice('day-before', DateTime(2026, 10, 6, 23, 30)),
      ...twice('tonight', DateTime(2026, 11, 3, 23, 30)),
      ...twice('tomorrow', DateTime(2026, 11, 4)),
    ];
    expect(_ids(usualFoods(rows, 'breakfast', at, limit: 9)),
        ['tonight1', 'first-day1']);
    expect(_ids(usualFoods(rows, 'breakfast', at, limit: 9, windowDays: 1)),
        ['tonight1']);
    expect(usualFoods(rows, 'breakfast', at, windowDays: 0), isEmpty);
  });

  test('names match across case, accents and any spacing, and the latest one '
      'wins', () {
    final rows = [
      _food('1', ' Café  Latte ', _day(10)),
      _food('2', 'cafe\u00a0latte', _day(12)),
      _food('3', 'CAFÉ\tLATTE', _day(11)),
      _food('4', 'Cafe Latte large', _day(9)),
    ];
    expect(_ids(usualFoods(rows, 'breakfast', _now)), ['2']);
    expect(_ids(recentFoods(rows)), ['2', '4']);
  });

  test('the product reference neither splits nor joins foods, and comes with '
      'the winner', () {
    final rows = [
      _food('1', 'Yogurt', _day(10), productRef: 'off:1'),
      _food('2', 'Yogurt', _day(11), productRef: 'off:2'),
      _food('3', 'Skyr', _day(9), productRef: 'off:2'),
    ];
    final recent = recentFoods(rows);
    expect(_ids(recent), ['2', '3']);
    expect(recent.first.productRef, 'off:2');
    expect(_ids(usualFoods(rows, 'breakfast', _now)), ['2']);
  });

  test('recentFoods puts foods eaten at the meal first, each group newest '
      'first', () {
    final rows = [
      _food('soup', 'Soup', _day(19), slot: 'lunch'),
      _food('oats', 'Oats', _day(12)),
      _food('egg-b', 'Eggs', _day(10)),
      _food('egg-d', 'Eggs', _day(18), slot: 'dinner'),
      _food('nuts', 'Nuts', _day(17), slot: null),
    ];
    expect(_ids(recentFoods(rows, slot: 'breakfast')),
        ['egg-d', 'oats', 'soup', 'nuts']);
    expect(_ids(recentFoods(rows, slot: 'snack')).first, 'nuts');
    expect(_ids(recentFoods(rows)), ['soup', 'egg-d', 'nuts', 'oats']);
  });

  test('limits hold, and a limit of zero or less gives nothing', () {
    final rows = [
      for (var i = 0; i < 15; i++) _food('f$i', 'Food $i', _day(1 + i)),
    ];
    expect(recentFoods(rows), hasLength(12));
    expect(_ids(recentFoods(rows, limit: 2)), ['f14', 'f13']);
    expect(recentFoods(rows, limit: 0), isEmpty);
    expect(recentFoods(rows, limit: -1), isEmpty);
    expect(usualFoods([...rows, ...rows], 'breakfast', _now, limit: -1),
        isEmpty);
  });

  test('blank names and unreadable times are skipped', () {
    final rows = [
      _food('1', '', _day(10)),
      _food('2', ' \t ', _day(11)),
      _food('3', 'Oats', null),
      _food('4', 'Eggs', _day(13)),
    ];
    expect(_ids(recentFoods(rows)), ['4']);
    expect(
        usualFoods(
            [...rows.take(3), ...rows.take(3)], 'breakfast', _now),
        isEmpty);
    expect(caloriesByDay([rows[2]]), isEmpty);
  });

  test('equal times give the same answer whatever order the entries come in',
      () {
    final rows = [
      _food('b', 'Rice', _day(10), slot: 'dinner', calories: 200),
      _food('a', 'Rice', _day(10), slot: 'dinner'),
      _food('d', 'Beans', _day(10), slot: 'dinner'),
      _food('c', 'Beans', _day(10), slot: 'dinner'),
    ];
    for (final order in [rows, rows.reversed.toList()]) {
      expect(_ids(recentFoods(order)), ['a', 'c']);
      expect(_ids(usualFoods(order, 'dinner', _now)), ['a', 'c']);
    }
  });

  test('caloriesByDay sums by local day, then rounds', () {
    final rows = [
      _food('1', 'A', _day(10, 0), calories: 100.4),
      _food('2', 'B', _day(10, 23, 59), calories: 100.4),
      _food('3', 'C', _day(11, 0), calories: 50),
      _food('4', 'D', _day(12), calories: null),
    ];
    expect(caloriesByDay(rows),
        {'2026-11-10': 201, '2026-11-11': 50, '2026-11-12': 0});
    expect(caloriesByDay(const []), isEmpty);
  });

  test('caloriesByDay keeps both clock-change days whole', () {
    final rows = [
      _food('1', 'A', DateTime(2026, 3, 8, 0, 30), calories: 1),
      _food('2', 'B', DateTime(2026, 3, 8, 23, 30), calories: 2),
      _food('3', 'C', DateTime(2026, 11, 1, 0, 30), calories: 4),
      _food('4', 'D', DateTime(2026, 11, 1, 23, 30), calories: 8),
    ];
    expect(caloriesByDay(rows), {'2026-03-08': 3, '2026-11-01': 12});
  });
}
