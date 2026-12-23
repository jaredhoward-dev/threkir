/**
 * What the food log already knows: the foods someone usually has at a meal,
 * the ones they had lately, and the calories each day added up to.
 *
 * TS twin of `apps/mobile_android/lib/food_memory.dart`.
 *
 * Two entries are the same food when their names match once case, accents and
 * spacing are folded. `product_ref` takes no part: a row shows only the name,
 * so two products under one name would read as a duplicate. The reference of
 * the entry that wins comes along with it.
 */

import { fold } from '../segments/catalogue_browse';
import { diaryWindow, isoDateOf } from './diary_day';
import type { MealSlot } from './nutrition_totals';

export interface FoodMemoryRow {
	id: string;
	item_name: string;
	meal_slot: MealSlot | null;
	started_at: string;
	calories: number | null;
}

interface Food<T> {
	entry: T;
	at: number;
	count: number;
	inSlot: boolean;
}

/// Not `trim()`, which strips U+0085 in Dart and keeps it in JavaScript.
export function foodKey(name: string): string {
	return fold(name.replace(/\s+/g, ' ').replace(/^ | $/g, ''));
}

/// Newest first. Items of one saved meal share a time, so the id settles it.
function newestFirst(a: { id: string }, aAt: number, b: { id: string }, bAt: number): number {
	if (aAt !== bAt) return bAt - aAt;
	return a.id < b.id ? -1 : a.id > b.id ? 1 : 0;
}

function distinctFoods<T extends FoodMemoryRow>(
	entries: Iterable<T>,
	slot: MealSlot | null,
): Food<T>[] {
	const foods = new Map<string, Food<T>>();
	for (const e of entries) {
		const at = new Date(e.started_at).getTime();
		if (!Number.isFinite(at)) continue;
		const key = foodKey(e.item_name);
		if (!key) continue;
		let food = foods.get(key);
		if (!food) {
			food = { entry: e, at, count: 0, inSlot: false };
			foods.set(key, food);
		}
		food.count++;
		if ((e.meal_slot ?? 'snack') === slot) food.inSlot = true;
		if (newestFirst(e, at, food.entry, food.at) < 0) {
			food.entry = e;
			food.at = at;
		}
	}
	return [...foods.values()];
}

function firstEntries<T>(foods: Food<T>[], limit: number): T[] {
	return foods.slice(0, Math.max(0, limit)).map((f) => f.entry);
}

/// Foods logged at least twice at `slot` in the `windowDays` calendar days
/// ending today, most often first and the more recent first on a tie. Each is
/// its latest entry at that meal.
export function usualFoods<T extends FoodMemoryRow>(
	entries: Iterable<T>,
	slot: MealSlot,
	now: Date,
	{ limit = 2, windowDays = 28 }: { limit?: number; windowDays?: number } = {},
): T[] {
	const window = diaryWindow(isoDateOf(now), windowDays);
	if (!window) return [];
	const start = new Date(window.startIso).getTime();
	const end = new Date(window.endIso).getTime();
	const atMeal = [...entries].filter((e) => {
		const at = new Date(e.started_at).getTime();
		return (e.meal_slot ?? 'snack') === slot && at >= start && at < end;
	});
	const foods = distinctFoods(atMeal, slot)
		.filter((f) => f.count >= 2)
		.sort((a, b) => b.count - a.count || newestFirst(a.entry, a.at, b.entry, b.at));
	return firstEntries(foods, limit);
}

/// Distinct foods newest first, those ever eaten at `slot` ahead of the rest.
/// Each is its latest entry at any meal.
export function recentFoods<T extends FoodMemoryRow>(
	entries: Iterable<T>,
	{ slot = null, limit = 12 }: { slot?: MealSlot | null; limit?: number } = {},
): T[] {
	const foods = distinctFoods(entries, slot).sort(
		(a, b) =>
			Number(b.inSlot) - Number(a.inSlot) || newestFirst(a.entry, a.at, b.entry, b.at),
	);
	return firstEntries(foods, limit);
}

/// Rounded calories per local `YYYY-MM-DD` day. A day whose entries carry no
/// calories is present at 0; a day with no entries is absent.
export function caloriesByDay(
	entries: Iterable<Pick<FoodMemoryRow, 'started_at' | 'calories'>>,
): Map<string, number> {
	const sums = new Map<string, number>();
	for (const e of entries) {
		const at = new Date(e.started_at);
		if (!Number.isFinite(at.getTime())) continue;
		const day = isoDateOf(at);
		sums.set(day, (sums.get(day) ?? 0) + (e.calories ?? 0));
	}
	return new Map([...sums].map(([day, kcal]) => [day, Math.round(kcal)]));
}
