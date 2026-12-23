import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/meal_template.dart';
import '../lib/recipe.dart';

double? _d(Object? v) => (v as num?)?.toDouble();

double _round1(double v) => (v * 10).round() / 10;

/// The Dart reader of `fixtures/saved_meal_log_cases.json`: the helpers the log
/// form uses for a saved meal or recipe write the entries
/// `private.saved_meal_entries` writes for a connected app (decisions § 3228).
/// The app logs one serving a tap; n servings are n times that, rounded to 0.1.
List<Map<String, Object?>> _entries(Map<String, dynamic> c) {
  final saved = c['saved'] as Map<String, dynamic>;
  final items = (saved['items'] as List).cast<Map<String, dynamic>>();
  final named = c['meal_slot'] as String?;
  final servings = _d(c['servings'])!;
  // A meal the runner names replaces the saved ones, as in
  // nutrition_saved_foods.dart.
  String? slot(Object? own) => named == null ? own as String? : null;
  double? amount(double? v) => v == null ? null : _round1(v * servings);
  Map<String, Object?> row(String name, String? mealSlot, double? kcal,
          double? protein, double? carbs, double? fat, String? ref) =>
      {
        'item_name': name,
        'meal_slot': mealSlot,
        'calories': amount(kcal),
        'protein_g': amount(protein),
        'carbs_g': amount(carbs),
        'fat_g': amount(fat),
        'product_ref': ref,
      };

  if (saved['kind'] == 'meal') {
    return [
      for (final e in entriesFromTemplate(
        PlannedTemplate(
          name: saved['name'] as String,
          mealSlot: slot(saved['meal_slot']),
          items: [
            for (final (i, it) in items.indexed)
              PlannedTemplateItem(
                position: i,
                itemName: it['item_name'] as String,
                mealSlot: slot(it['meal_slot']),
                calories: _d(it['calories']),
                proteinG: _d(it['protein_g']),
                carbsG: _d(it['carbs_g']),
                fatG: _d(it['fat_g']),
                externalId: it['external_id'] as String?,
              ),
          ],
        ),
        slotOverride: named,
      ))
        row(e.itemName, e.mealSlot, e.calories, e.proteinG, e.carbsG, e.fatG,
            e.productRef),
    ];
  }
  final e = logInputFromRecipe(
    PlannedRecipe(
      name: saved['name'] as String,
      servings: _d(saved['servings'])!,
      mealSlot: slot(saved['meal_slot']),
      ingredients: [
        for (final (i, it) in items.indexed)
          PlannedRecipeIngredient(
            position: i,
            itemName: it['item_name'] as String,
            quantity: _d(it['quantity'])!,
            calories: _d(it['calories']),
            proteinG: _d(it['protein_g']),
            carbsG: _d(it['carbs_g']),
            fatG: _d(it['fat_g']),
            externalId: it['external_id'] as String?,
          ),
      ],
    ),
    slotOverride: named,
  );
  return [
    if (e != null)
      row(e.itemName, e.mealSlot, e.calories, e.proteinG, e.carbsG, e.fatG,
          e.productRef),
  ];
}

void main() {
  final fixture = jsonDecode(
          File('../../fixtures/saved_meal_log_cases.json').readAsStringSync())
      as Map<String, dynamic>;
  for (final c in (fixture['cases'] as List).cast<Map<String, dynamic>>()) {
    test('logging a saved meal agrees with the database: ${c['name']}', () {
      expect(_entries(c), c['expect']);
    });
  }
}
