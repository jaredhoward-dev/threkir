/**
 * Changing a food that is already in the diary, and logging it again.
 *
 * Web-only as a module; the rules are the ones
 * `apps/mobile_android/lib/widgets/nutrition_edit_sheet.dart` applies.
 */

import type { FoodEntry, FoodEntryInput } from '#lib/core/data.ts';
import { fold } from '../segments/catalogue_browse';
import type { MealSlot } from './nutrition_totals';

/// How many times the logged food the edit form accepts.
export const AMOUNT_BOUNDS = { min: 0.01, max: 100 } as const;

/// The figures the form shows and lets a person correct.
export const FIGURE_KEYS = ['calories', 'protein_g', 'carbs_g', 'fat_g'] as const;

/// The rest follow the amount without being shown.
const FOLLOWING_KEYS = [
	'fiber_g',
	'sugar_g',
	'sodium_mg',
	'saturated_fat_g',
	'cholesterol_mg',
] as const;

export type FigureKey = (typeof FIGURE_KEYS)[number];
type NutrientKey = FigureKey | (typeof FOLLOWING_KEYS)[number];

/// What the columns hold: numeric(7,1) for calories and sodium, numeric(6,1)
/// for the rest. A larger value is refused by the database.
export function nutrientMax(key: NutrientKey): number {
	return key === 'calories' || key === 'sodium_mg' ? 999999 : 99999;
}

/// Whether `amount` is one the form can save. An empty field reads as null.
export function isValidAmount(amount: number | null): amount is number {
	return amount !== null && amount >= AMOUNT_BOUNDS.min && amount <= AMOUNT_BOUNDS.max;
}

const round1 = (v: number) => Math.round(v * 10) / 10;

/// `base` (a value at amount 1) at `amount`, to the one decimal the columns
/// hold. Unknown stays unknown, and amount 1 leaves a stored value as it is.
export function figureAt(base: number | null, amount: number): number | null {
	return base === null || amount === 1 ? base : round1(base * amount);
}

/// The value at amount 1 behind a figure typed while the form shows `amount`,
/// so correcting a figure and changing the amount work in either order.
export function figureBase(typed: number | null, amount: number): number | null {
	return typed === null ? null : round1(typed) / amount;
}

export function isValidFigure(key: FigureKey, value: number | null): boolean {
	return value === null || (value >= 0 && value <= nutrientMax(key));
}

export type FigureBases = Record<FigureKey, number | null>;

/// The columns an edit changes, empty when it changes nothing. A figure the
/// person emptied is written as null: unknown, not 0. An entry with no meal is
/// shown as a snack, so keeping it there writes no meal.
export function foodEntryPatch(
	entry: FoodEntry,
	edit: { name: string; slot: MealSlot; amount: number; figures: FigureBases },
): Partial<FoodEntryInput> {
	const patch: Partial<FoodEntryInput> = {};
	const name = edit.name.trim();
	if (name && name !== entry.item_name) patch.item_name = name;
	if (edit.slot !== (entry.meal_slot ?? 'snack')) patch.meal_slot = edit.slot;
	for (const key of FIGURE_KEYS) {
		const value = figureAt(edit.figures[key], edit.amount);
		if (value !== entry[key]) patch[key] = value;
	}
	if (edit.amount !== 1) {
		for (const key of FOLLOWING_KEYS) {
			const value = figureAt(entry[key], edit.amount);
			if (value !== null) patch[key] = Math.min(value, nutrientMax(key));
		}
	}
	return patch;
}

/// Two entries with one key are the same food, folded as `food_memory.ts` does so
/// a usual food's tick and the list agree.
export function foodNameKey(name: string): string {
	return fold(name.replace(/\s+/g, ' ').replace(/^ | $/g, ''));
}

/// `entry` as a new log at `slot`. An amount that was an estimate still is
/// one; the key of the original write (`external_id`) does not come along.
export function repeatEntry(entry: FoodEntry, slot: MealSlot): FoodEntryInput {
	return {
		calories: entry.calories,
		protein_g: entry.protein_g,
		carbs_g: entry.carbs_g,
		fat_g: entry.fat_g,
		fiber_g: entry.fiber_g,
		sugar_g: entry.sugar_g,
		sodium_mg: entry.sodium_mg,
		saturated_fat_g: entry.saturated_fat_g,
		cholesterol_mg: entry.cholesterol_mg,
		item_name: entry.item_name,
		meal_slot: slot,
		product_ref: entry.product_ref,
		is_estimate: entry.is_estimate,
	};
}
