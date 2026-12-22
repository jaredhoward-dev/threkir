import 'package:core_models/core_models.dart' show FoodEntry;

import 'catalogue_browse.dart' show fold;
import 'diary_day.dart';

/// What the food log already knows: the foods someone usually has at a meal,
/// the ones they had lately, and the calories each day added up to.
///
/// Dart twin of `apps/web/src/lib/nutrition/food_memory.ts`.
///
/// Two entries are the same food when their names match once case, accents and
/// spacing are folded. `productRef` takes no part: a row shows only the name,
/// so two products under one name would read as a duplicate. The reference of
/// the entry that wins comes along with it.

final _spaces = RegExp(r'\s+');
final _edgeSpace = RegExp(r'^ | $');

/// What makes two names the same food. Not `trim()`, which strips U+0085 in Dart and keeps it in JavaScript.
String foodKey(String name) =>
    fold(name.replaceAll(_spaces, ' ').replaceAll(_edgeSpace, ''));

class _Food {
  _Food(this.entry, this.at);
  FoodEntry entry;
  int at;
  int count = 0;
  bool inSlot = false;
}

/// Newest first. Items of one saved meal share a time, so the id settles it.
/// Milliseconds, because that is all a JavaScript date keeps.
int _newestFirst(FoodEntry a, int aAt, FoodEntry b, int bAt) =>
    aAt != bAt ? bAt.compareTo(aAt) : a.id.compareTo(b.id);

List<_Food> _distinctFoods(Iterable<FoodEntry> entries, String? slot) {
  final foods = <String, _Food>{};
  for (final e in entries) {
    final at = e.startedAt?.millisecondsSinceEpoch;
    if (at == null) continue;
    final key = foodKey(e.itemName);
    if (key.isEmpty) continue;
    final food = foods.putIfAbsent(key, () => _Food(e, at));
    food.count++;
    if ((e.mealSlot ?? 'snack') == slot) food.inSlot = true;
    if (_newestFirst(e, at, food.entry, food.at) < 0) {
      food.entry = e;
      food.at = at;
    }
  }
  return foods.values.toList();
}

List<FoodEntry> _firstEntries(List<_Food> foods, int limit) =>
    [for (final f in foods.take(limit < 0 ? 0 : limit)) f.entry];

/// Foods logged at least twice at [slot] in the [windowDays] calendar days
/// ending today, most often first and the more recent first on a tie. Each is
/// its latest entry at that meal.
List<FoodEntry> usualFoods(
  Iterable<FoodEntry> entries,
  String slot,
  DateTime now, {
  int limit = 2,
  int windowDays = 28,
}) {
  final window = diaryWindow(isoDateOf(now), windowDays);
  if (window == null) return const [];
  final atMeal = entries.where((e) {
    final at = e.startedAt;
    return at != null &&
        (e.mealSlot ?? 'snack') == slot &&
        !at.isBefore(window.start) &&
        at.isBefore(window.end);
  });
  final foods = _distinctFoods(atMeal, slot)
      .where((f) => f.count >= 2)
      .toList()
    ..sort((a, b) => a.count != b.count
        ? b.count.compareTo(a.count)
        : _newestFirst(a.entry, a.at, b.entry, b.at));
  return _firstEntries(foods, limit);
}

/// Distinct foods newest first, those ever eaten at [slot] ahead of the rest.
/// Each is its latest entry at any meal.
List<FoodEntry> recentFoods(
  Iterable<FoodEntry> entries, {
  String? slot,
  int limit = 12,
}) {
  final foods = _distinctFoods(entries, slot)
    ..sort((a, b) => a.inSlot != b.inSlot
        ? (a.inSlot ? -1 : 1)
        : _newestFirst(a.entry, a.at, b.entry, b.at));
  return _firstEntries(foods, limit);
}

/// Rounded calories per local `YYYY-MM-DD` day. A day whose entries carry no
/// calories is present at 0; a day with no entries is absent.
Map<String, int> caloriesByDay(Iterable<FoodEntry> entries) {
  final sums = <String, double>{};
  for (final e in entries) {
    final at = e.startedAt;
    if (at == null) continue;
    final day = isoDateOf(at);
    sums[day] = (sums[day] ?? 0) + (e.calories ?? 0);
  }
  return sums.map((day, kcal) => MapEntry(day, kcal.round()));
}
