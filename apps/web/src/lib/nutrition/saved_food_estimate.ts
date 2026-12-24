// The estimate mark on a logged saved meal or recipe (decisions § 3251).
//
// `meal_template_items` and `recipe_ingredients` have no estimate column, so
// the mark is read back from the food log: a saved food with the name and
// amounts of an entry marked as a guess is that guess. The phone
// (`_estimatedFoods` in nutrition_saved_foods.dart) and the database
// (`private.saved_meals`) use the same rule.

export interface FoodAmounts {
	item_name: string;
	calories: number | null;
	protein_g: number | null;
	carbs_g: number | null;
	fat_g: number | null;
}

/// Amounts to 0.1, which is all the server's columns keep.
export function foodKey(f: FoodAmounts): string {
	const tenths = (v: number | null) => (v === null ? null : Math.round(v * 10));
	return JSON.stringify([
		f.item_name.trim(),
		tenths(f.calories),
		tenths(f.protein_g),
		tenths(f.carbs_g),
		tenths(f.fat_g),
	]);
}

export function estimatedFoodKeys(estimates: readonly FoodAmounts[]): Set<string> {
	return new Set(estimates.map(foodKey));
}

/// The keys from a diary read that may fail. The mark is auxiliary to the log
/// (conventions.md § Layered resilience): a read that fails must not stop the
/// food being logged, so it answers "no estimates" and says so on the console.
/// The entry is then written unmarked, which the runner can put right in the
/// diary; a log that failed is a meal they have to enter again.
export async function estimatedFoodKeysOrNone(
	read: () => Promise<readonly FoodAmounts[]>,
): Promise<Set<string>> {
	try {
		return estimatedFoodKeys(await read());
	} catch (e) {
		console.warn('estimate lookup failed; logging without the estimate mark', e);
		return new Set();
	}
}

/// One flag per saved meal item, in order: each is logged as its own entry.
export function mealItemEstimates(items: readonly FoodAmounts[], keys: ReadonlySet<string>): boolean[] {
	return items.map((it) => keys.has(foodKey(it)));
}

/// A recipe logs as one entry, a guess when any ingredient is.
export function recipeIsEstimate(ingredients: readonly FoodAmounts[], keys: ReadonlySet<string>): boolean {
	return ingredients.some((it) => keys.has(foodKey(it)));
}
