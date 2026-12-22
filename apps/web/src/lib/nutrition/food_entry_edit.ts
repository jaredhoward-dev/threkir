/**
 * Changing a food that is already in the diary, and logging it again.
 *
 * Web-only; the Flutter diary edits through its own local store.
 */

import type { FoodEntry, FoodEntryInput } from '#lib/core/data.ts';
import type { MealSlot } from './nutrition_totals';

/// The share of the logged food the edit form accepts. The top keeps a
/// mistyped 20 from writing a day of calories as one snack.
export const AMOUNT_BOUNDS = { min: 0.05, max: 20 } as const;

const NUTRIENTS = [
	'calories',
	'protein_g',
	'carbs_g',
	'fat_g',
	'fiber_g',
	'sugar_g',
	'sodium_mg',
	'saturated_fat_g',
	'cholesterol_mg',
] as const;

export type EntryNutrients = Pick<FoodEntry, (typeof NUTRIENTS)[number]>;

/// Whether `amount` is one the form can save. An empty field reads as null.
export function isValidAmount(amount: number | null): amount is number {
	return amount !== null && amount >= AMOUNT_BOUNDS.min && amount <= AMOUNT_BOUNDS.max;
}

/// Every nutrient times `amount`: whole calories, one decimal for the rest,
/// as the columns hold. A nutrient the entry does not state stays unstated.
export function scaleNutrients(entry: EntryNutrients, amount: number): EntryNutrients {
	const out = {} as EntryNutrients;
	for (const key of NUTRIENTS) {
		const value = entry[key];
		const step = key === 'calories' ? 1 : 10;
		out[key] = value === null || amount === 1 ? value : Math.round(value * amount * step) / step;
	}
	return out;
}

/// The columns an edit changes, empty when it changes nothing. An entry with
/// no meal is shown as a snack, so keeping it there writes no meal.
export function foodEntryPatch(
	entry: FoodEntry,
	edit: { name: string; slot: MealSlot; amount: number },
): Partial<FoodEntryInput> {
	const patch: Partial<FoodEntryInput> = {};
	const name = edit.name.trim();
	if (name && name !== entry.item_name) patch.item_name = name;
	if (edit.slot !== (entry.meal_slot ?? 'snack')) patch.meal_slot = edit.slot;
	if (edit.amount !== 1) Object.assign(patch, scaleNutrients(entry, edit.amount));
	return patch;
}

/// `entry` as a new log at `slot`. An amount that was an estimate still is
/// one; the key of the original write (`external_id`) does not come along.
export function repeatEntry(entry: FoodEntry, slot: MealSlot): FoodEntryInput {
	return {
		...scaleNutrients(entry, 1),
		item_name: entry.item_name,
		meal_slot: slot,
		product_ref: entry.product_ref,
		is_estimate: entry.is_estimate,
	};
}
