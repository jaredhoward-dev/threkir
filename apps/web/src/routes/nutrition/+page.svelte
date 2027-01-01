<script lang="ts">
	import { localStore } from '#lib/core/browser_storage.ts';
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import { onMount, tick, untrack } from 'svelte';
	import { SvelteSet } from 'svelte/reactivity';
	import { page } from '$app/state';
	import { goto } from '$app/navigation';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { supabase } from '#lib/core/supabase.ts';
	import { valueLimit } from '#lib/core/column_limits.ts';
	import {
		fetchFoodLogWithError,
		fetchLatestWeightKg,
		fetchRunsWithError,
		fetchGymWorkoutsWithError,
		createFoodEntry,
		deleteFoodEntry,
		fetchFoodHistory,
		fetchMealTemplatesWithError,
		fetchMealTemplateDetail,
		createMealTemplate,
		deleteMealTemplate,
		logMealTemplate,
		fetchRecipesWithError,
		fetchRecipeDetail,
		createRecipe,
		deleteRecipe,
		logRecipe,
		fetchHealthDataConsented,
		isFoodConsentRequiredError,
		fetchWaterIntake,
		adjustWaterIntake,
		importDeviceWater,
		fetchNutritionPlansWithError,
		fetchNutritionPlansByIds,
		fetchMyNutritionAssignmentsWithError,
		followNutritionPlan,
		planAssignmentOf,
		planTargetsOf,
		type FoodEntry,
		type MealTemplateSummary,
		type RecipeSummary,
	} from '#lib/core/data.ts';
	import {
		activeAssignmentForDate,
		planDraftFromTargets,
		type PlanDraft,
	} from '#lib/nutrition/meal_plan.ts';
	import { nutritionAdherence } from '#lib/nutrition/nutrition_adherence.ts';
	import type { NutritionPlan, NutritionPlanAssignment } from '#lib/types.ts';
	import { templateFromEntries } from '#lib/nutrition/meal_template.ts';
	import { recipeFromEntries } from '#lib/nutrition/recipe.ts';
	import { loadSettings, effective } from '#lib/settings/settings.ts';
	import {
		computeNutritionTargets,
		ageFromDob,
		type ActivityLevel,
		type BodyMetricsInput,
		type WeightGoal,
		type NutritionTargets,
	} from '#lib/nutrition/nutrition_targets.ts';
	import { healthUseDob } from '#lib/core/health_consent.ts';
	import { dayExercise, planDayTargets } from '#lib/nutrition/day_exercise.ts';
	import {
		sumMacros,
		groupByMealSlot,
		MEAL_SLOTS,
		ringFraction,
		type MealSlot,
	} from '#lib/nutrition/nutrition_totals.ts';
	import { foodKey, usualFoods } from '#lib/nutrition/food_memory.ts';
	import { repeatEntry } from '#lib/nutrition/food_entry_edit.ts';
	import { macroBudget, type MacroKind } from '#lib/nutrition/nutrition_budget.ts';
	import { hydrationTargetMl, hydrationBudget } from '#lib/nutrition/hydration.ts';
	import {
		extendedNutrientTargets,
		extendedNutrientBudgets,
	} from '#lib/nutrition/extended_nutrients.ts';
	import { weeklyIntakeSummary, weeklyProteinSummary } from '#lib/nutrition/nutrition_week.ts';
	import {
		DIARY_DATE_PARAM,
		diaryWindow,
		entryTimestampFor,
		isDiaryToday,
		isoDateOf,
		latestDiaryDate,
		msUntilNextLocalMidnight,
		resolveDiaryDate,
		stepDiaryDate,
		trailingDates,
	} from '#lib/nutrition/diary_day.ts';
	import { formatDate } from '#lib/format/time.ts';
	import type { FoodMacros } from '#lib/nutrition/food_search.ts';
	import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { formatDecimal, formatInteger } from '#lib/format/number.ts';
	import { noteModalityData } from '#lib/stores/modality_visibility.svelte.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { toastMovedToTrash } from '#lib/settings/moved_to_trash_toast.ts';
	import { moveDeviceWater } from '#lib/nutrition/water_move.ts';
	import { WaterDays, waterQueueKey, withTabLock, type WaterDayView } from '#lib/nutrition/water_days.ts';
	import { deferDestructive } from '#lib/stores/undo.svelte.ts';
	import Modal from '#lib/components/Modal.svelte';
	import DeleteItemDialog from '#lib/components/DeleteItemDialog.svelte';
	import type { DeleteChoice, DeleteOutcome } from '#lib/settings/recently_deleted.ts';
	import ActionMenu from '#lib/components/ActionMenu.svelte';
	import type { ActionMenuItem } from '#lib/util/action_menu.ts';
	import FoodEntryEditor from '#lib/components/FoodEntryEditor.svelte';
	import LogFoodPanel from '#lib/components/LogFoodPanel.svelte';
	import HealthConsentNotice from '#lib/components/HealthConsentNotice.svelte';
	import MealPlanEditor from '#lib/components/MealPlanEditor.svelte';
	import NutritionPlanLibrary from '#lib/components/NutritionPlanLibrary.svelte';
	import NutritionAdherencePanel from '#lib/components/NutritionAdherencePanel.svelte';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';

	// The diary day the page is showing — today unless `?date=` names an
	// earlier one. Held as state rather than derived so `load()` and every
	// write path read exactly the day the header shows.
	let viewDate = $state(isoDateOf(new Date()));
	let todayIso = $state(isoDateOf(new Date()));
	let yesterdayIso = $state(stepDiaryDate(isoDateOf(new Date()), -1, new Date()));
	// Tomorrow when an entry is dated there, else today; null until asked.
	let latestDay = $state<string | null>(null);
	let authReady = $state(false);
	// Deliberately plain `let`, not `$state`: the URL effect below writes them
	// and must not re-run on its own writes.
	let loadedDate: string | null = null;
	let loadGen = 0;

	let loading = $state(true);
	let loadError = $state<string | null>(null);
	let showLog = $state(false);
	let logSlot = $state<MealSlot | undefined>(undefined);
	let dayEntries = $state<FoodEntry[]>([]);
	// Deleted here and held behind the undo bar, so a reload while it is up
	// still reads them back.
	let removedIds = $state<string[]>([]);
	const entries = $derived(dayEntries.filter((e) => !removedIds.includes(e.id)));
	let editing = $state<FoodEntry | null>(null);
	let editor = $state<ReturnType<typeof FoodEntryEditor> | null>(null);
	let logPanel = $state<ReturnType<typeof LogFoodPanel> | null>(null);
	// The food logged in the four weeks before `day`, kept with the day it is
	// for so one day's usual foods never show on another.
	let foodHistory = $state.raw<{ day: string; rows: FoodEntry[] } | null>(null);
	const USUAL_LIMIT = 4;
	const addingUsual = new SvelteSet<string>();
	let targets = $state<NutritionTargets | null>(null);
	let exerciseKcal = $state(0);
	let weekDays = $state<{ iso: string; label: string; calories: number; protein: number; logged: boolean }[]>([]);
	let waterByDay = $state<Record<string, WaterDayView>>({});
	const waterMl = $derived(waterByDay[viewDate]?.ml ?? null);
	const waterFailed = $derived(waterByDay[viewDate]?.failed ?? false);
	let weightKg = $state<number | null>(null);
	// The weight or the profile could not be read: the goals worked out from
	// them are left out, and nobody is asked to add what they already gave.
	let bodyUnknown = $state(false);
	let exerciseMinutes = $state(0);
	// The viewed day's runs or lifts could not be read: the goals on screen
	// leave exercise out and say so, never as a day with none.
	let exerciseUnknown = $state(false);
	let exerciseRetrying = $state(false);

	let plans = $state<NutritionPlan[]>([]);
	let assignments = $state<NutritionPlanAssignment[]>([]);
	let governingPlan = $state<NutritionPlan | null>(null);
	let isTrainingDay = $state(false);
	let bodyInput = $state<BodyMetricsInput | null>(null);
	let showPlanEditor = $state(false);
	let planSeed = $state<PlanDraft | null>(null);
	let followingPlanId = $state<string | null>(null);

	let templates = $state<MealTemplateSummary[]>([]);
	let templatesError = $state(false);
	// What a save dialog is about: one meal, as it stood when the dialog opened,
	// so a day that changes underneath cannot swap in another one's food.
	let mealEntries = $state.raw<FoodEntry[]>([]);
	let showSaveMeal = $state(false);
	let mealName = $state('');
	let savingMeal = $state(false);
	let loggingTemplateId = $state<string | null>(null);
	let confirmDeleteTemplate = $state<MealTemplateSummary | null>(null);

	let recipes = $state<RecipeSummary[]>([]);
	let recipesError = $state(false);
	let showSaveRecipe = $state(false);
	let recipeName = $state('');
	// `recipes.servings` has a floor of 1 in the column and no ceiling there —
	// but `numeric(5,1)` has one, so an unbounded field turns a mistyped 9 into
	// a raw 22003 rather than a 23514 (decisions § 792).
	const servingsBounds = valueLimit('recipes.servings');
	let recipeServings = $state(servingsBounds.min);
	let savingRecipe = $state(false);
	let loggingRecipeId = $state<string | null>(null);
	let confirmDeleteRecipe = $state<RecipeSummary | null>(null);

	const WATER_UNIT_ML = 250;

	/// Days of intake the trend chart covers, ending on the viewed day.
	const TREND_DAYS = 7;

	const consumed = $derived<FoodMacros>(sumMacros(entries));
	const meals = $derived.by(() => {
		const logged = new Map(groupByMealSlot(entries).map((g) => [g.slot, g]));
		const past = foodHistory?.day === viewDate ? foodHistory.rows : [];
		// From the days before this one, so adding a food here reorders nothing.
		const dayBefore = new Date(`${stepDiaryDate(viewDate, -1, new Date())}T12:00:00`);
		return MEAL_SLOTS.map((slot) => {
			const rows = logged.get(slot)?.entries ?? [];
			return {
				slot,
				entries: rows,
				calories: knownCalories(rows),
				eaten: new Set(rows.map((e) => foodKey(e.item_name))),
				usual: usualFoods(past, slot, dayBefore, { limit: USUAL_LIMIT }),
			};
		});
	});

	/// Null when no entry says how many calories it has: unknown, not 0.
	function knownCalories(rows: FoodEntry[]): number | null {
		return rows.some((e) => e.calories !== null) ? sumMacros(rows).calories : null;
	}

	function litres(ml: number): string {
		return formatDecimal(ml / 1000, 2, currentLocale()).replace(/[.,]?0+$/, '');
	}

	onMount(async () => {
		await auth.ready();
		if (!auth.user) {
			loading = false;
			return;
		}
		void openWater(auth.user.id).send();
		authReady = true;
	});

	/// Claude can log a meal up to a day ahead, so the diary opens tomorrow when
	/// something is there. A failed read leaves today as the last day.
	async function probeLatestDay() {
		const now = new Date();
		const today = isoDateOf(now);
		const ahead = diaryWindow(
			isoDateOf(new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1)),
		);
		const res = ahead
			? await fetchFoodLogWithError(ahead.startIso, ahead.endIso).catch(() => null)
			: null;
		if (isoDateOf(new Date()) !== today) return;
		latestDay = latestDiaryDate(res?.entries.map((e) => e.started_at) ?? [], now);
	}

	// The URL owns which day is shown, so a back-filled day is linkable and the
	// browser's back button steps days. `?date=` is resolved fail-closed —
	// a malformed or future value lands on today rather than an empty day.
	$effect(() => {
		const requested = page.url.searchParams.get(DIARY_DATE_PARAM);
		const now = new Date();
		const today = isoDateOf(now);
		todayIso = today;
		yesterdayIso = stepDiaryDate(today, -1, now);
		// A later day can only be answered once the probe has been.
		if (latestDay === null && requested !== null && requested > today) {
			if (authReady) untrack(() => void probeLatestDay());
			return;
		}
		const next = resolveDiaryDate(requested, now, latestDay ?? today);
		viewDate = next;
		if (!authReady || next === loadedDate) return;
		loadedDate = next;
		showSaveMeal = false;
		showSaveRecipe = false;
		// The fetch is a side effect of the URL changing, not a dependency of it:
		// untracked so `load`'s own synchronous reads (`viewDate`, the auth store)
		// cannot re-arm the effect that just wrote them.
		untrack(
			() =>
				void load().then(() => {
					if (latestDay === null) void probeLatestDay();
				}),
		);
	});

	// The effect above is the ONLY thing that recomputed the day, and it fires on
	// a URL or auth change — never on the clock. So a tab left open past local
	// midnight kept labelling the previous day "Today" and kept the Next-day step
	// disabled. Nothing was ever written to the wrong day (every write resolves
	// `entryTimestampFor(viewDate, new Date())` at save time), but the header lied.
	//
	// Two triggers, each costing one wakeup a day rather than the 1440 a polling
	// interval would: a single timeout armed for the next local midnight, which is
	// the only thing that reaches a tab that stays VISIBLE across it (a kitchen
	// screen, a second monitor); and a visibility check for the tab that was
	// backgrounded across it, where the browser throttled that timer or the
	// machine slept through it entirely.
	let rolloverTimer: ReturnType<typeof setTimeout> | null = null;

	function armRollover(now: Date) {
		if (rolloverTimer !== null) clearTimeout(rolloverTimer);
		rolloverTimer = setTimeout(syncDay, msUntilNextLocalMidnight(now));
	}

	function syncDay() {
		const now = new Date();
		const iso = isoDateOf(now);
		if (iso !== todayIso) {
			todayIso = iso;
			yesterdayIso = stepDiaryDate(iso, -1, now);
			// Re-resolved from the URL, not stepped from `viewDate`: a bare
			// `/nutrition` means "today" and must follow the clock onto the new day,
			// while an explicit past `?date=` stays exactly where it is and only
			// changes its label. `latestDay` does re-run the effect above, which
			// finds this day already loaded.
			latestDay = iso;
			void probeLatestDay();
			const next = resolveDiaryDate(page.url.searchParams.get(DIARY_DATE_PARAM), now);
			if (next !== viewDate) {
				viewDate = next;
				loadedDate = next;
				void load();
			}
		}
		armRollover(now);
	}

	onMount(() => {
		const onVisibility = () => {
			if (document.visibilityState === 'visible') {
				syncDay();
				sendWater();
				// A connected app or another device may have added some since.
				void loadWater(viewDate);
			}
		};
		document.addEventListener('visibilitychange', onVisibility);
		armRollover(new Date());
		return () => {
			document.removeEventListener('visibilitychange', onVisibility);
			if (rolloverTimer !== null) clearTimeout(rolloverTimer);
		};
	});

	// A food log is health data, kept only with health-data consent (decisions
	// § 2514). Without it the diary reads empty (the rows are hidden, not
	// deleted) and every log is refused, so the page says so once, at the top.
	let foodConsentAbsent = $state(false);
	$effect(() => {
		fetchHealthDataConsented().then(
			(given) => (foodConsentAbsent = !given),
			() => {},
		);
	});

	/// `quiet` keeps the page on screen while it re-reads after a write, so
	/// the button just pressed is still there to hold focus.
	async function load({ quiet = false } = {}) {
		if (!auth.user) return;
		const day = viewDate;
		const dayWindow = diaryWindow(day);
		const trendWindow = diaryWindow(day, TREND_DAYS);
		if (!dayWindow || !trendWindow) return;
		// Stepping days faster than the network answers leaves two loads in
		// flight; only the newest may write, or a slow response repaints the day
		// the user has already left.
		const gen = ++loadGen;
		const current = () => gen === loadGen;
		if (!quiet) loading = true;
		loadError = null;
		try {
			// The food-log read is the primary surface: distinguish a real fetch
			// failure from a genuinely empty day so a transient error doesn't show
			// "nothing logged" and invite re-logging meals the user already has.
			const dayFood = await fetchFoodLogWithError(dayWindow.startIso, dayWindow.endIso);
			if (!current()) return;
			if (dayFood.error) {
				loadError = errorCopy(dayFood.error, m, 'nutrition: day food');
				loading = false;
				return;
			}
			dayEntries = dayFood.entries;
			if (foodHistory?.day !== day) void loadFoodHistory(day);

			// Targets: assemble body metrics + activity/goal prefs, plus the
			// viewed day's runs + gym sessions for the "base + exercise" goal.
			const [settings, weight, profileRes, dayRuns, dayGym] = await Promise.all([
				loadSettings(auth.user.id),
				fetchLatestWeightKg().then(
					(kg) => ({ kg, error: null }),
					(error: unknown) => ({ kg: null, error }),
				),
				supabase.rpc('get_my_profile', undefined, { get: true }).maybeSingle(),
				fetchRunsWithError({
					startedAtFrom: dayWindow.startIso,
					startedAtBefore: dayWindow.endIso,
				}),
				fetchGymWorkoutsWithError({
					startedAtFrom: dayWindow.startIso,
					startedAtBefore: dayWindow.endIso,
				}),
			]);
			if (!current()) return;
			const bodyError = weight.error ?? profileRes.error;
			if (bodyError) console.warn('nutrition: body metrics read failed', bodyError);
			bodyUnknown = bodyError !== null;
			weightKg = bodyUnknown ? null : weight.kg;
			// The diary stays usable when the day's exercise cannot be read, so
			// this is its own state with its own retry, not the page's error.
			const exercise = dayExercise({ runs: dayRuns, gym: dayGym, weightKg });
			if (!exercise.known) console.warn('nutrition: day exercise read failed', exercise.error);
			exerciseUnknown = !exercise.known;
			isTrainingDay = exercise.known && exercise.trainingDay;
			exerciseKcal = exercise.known ? exercise.kcal : 0;
			exerciseMinutes = exercise.known ? exercise.minutes : 0;
			const prof = profileRes.data as
				| { height_cm: number | null; gender: string | null }
				| null;
			const body: BodyMetricsInput = {
				weightKg,
				heightCm: prof?.height_cm ?? null,
				// A calorie target is an Art 9 use of the age record, which
				// carries no consent term of its own (§ 718 / § 722). The
				// consent stamp rides on the same `get_my_profile()` row.
				ageYears: ageFromDob(healthUseDob(profileRes.data), Date.now()),
				sex: prof?.gender ?? null,
				activityLevel: effective<ActivityLevel>(settings, 'nutrition_activity_level', 'moderate') ?? 'moderate',
				goal: effective<WeightGoal>(settings, 'nutrition_goal', 'maintain') ?? 'maintain',
			};
			bodyInput = bodyUnknown ? null : body;
			targets = computeNutritionTargets({ ...body, exerciseKcal });

			// The plan governing this day replaces the computed target, so a
			// failed read of it cannot fall back to the computed numbers: that
			// would show a follower the wrong target as if it were theirs.
			const [planRes, assignRes] = await Promise.all([
				fetchNutritionPlansWithError(),
				fetchMyNutritionAssignmentsWithError(),
			]);
			if (!current()) return;
			const planError = planRes.error ?? assignRes.error;
			if (planError !== null) {
				loadError = errorCopy(planError, m, 'nutrition: plans');
				loading = false;
				return;
			}
			plans = planRes.plans;
			assignments = assignRes.assignments;
			const governing = activeAssignmentForDate(assignments.map(planAssignmentOf), day);
			let plan = governing ? (plans.find((p) => p.id === governing.planId) ?? null) : null;
			if (governing && plan === null) {
				plan = (await fetchNutritionPlansByIds([governing.planId]))[0] ?? null;
				if (!current()) return;
			}
			governingPlan = plan;

			// Trend: the seven days ending on the viewed day. Surface a fetch
			// failure the same way the day's-food path does — otherwise the
			// swallowed error leaves an empty trend chart indistinguishable from
			// a week with nothing logged.
			const week = await fetchFoodLogWithError(trendWindow.startIso, trendWindow.endIso);
			if (!current()) return;
			if (week.error) {
				loadError = errorCopy(week.error, m, 'nutrition: week trend');
				loading = false;
				return;
			}
			const calByDay = new Map<string, number>();
			const proByDay = new Map<string, number>();
			for (const e of week.entries) {
				const key = isoDateOf(new Date(e.started_at));
				calByDay.set(key, (calByDay.get(key) ?? 0) + (e.calories ?? 0));
				proByDay.set(key, (proByDay.get(key) ?? 0) + (e.protein_g ?? 0));
			}
			weekDays = trailingDates(day, TREND_DAYS).map((iso) => ({
				iso,
				label: new Date(`${iso}T00:00:00`).toLocaleDateString(undefined, { weekday: 'short' }),
				calories: Math.round(calByDay.get(iso) ?? 0),
				protein: Math.round(proByDay.get(iso) ?? 0),
				logged: calByDay.has(iso),
			}));

			await loadWater(day);
			if (!current()) return;

			await loadTemplates();
			await loadRecipes();
		} catch (e) {
			// A failed secondary load (week trend, water, targets) must not render
			// as an empty page indistinguishable from "nothing logged" — surface
			// the same load-error banner the primary day's-food path uses.
			console.warn('nutrition load failed', e);
			if (current()) loadError = errorCopy(e, m, 'nutrition: loadError');
		}
		if (current()) loading = false;
	}

	async function retryExercise() {
		if (exerciseRetrying) return;
		exerciseRetrying = true;
		try {
			await load({ quiet: true });
		} finally {
			exerciseRetrying = false;
		}
	}

	/// The one-tap usual foods are a shortcut, so a failed read leaves them out.
	async function loadFoodHistory(day: string) {
		const before = diaryWindow(stepDiaryDate(day, -1, new Date()), 28);
		if (!before) return;
		try {
			const rows = await fetchFoodHistory(before.startIso, before.endIso);
			if (day === viewDate) foodHistory = { day, rows };
		} catch (e) {
			console.warn('usual foods not read', e);
		}
	}

	async function loadTemplates() {
		const res = await fetchMealTemplatesWithError();
		templates = res.templates;
		templatesError = res.error !== null;
	}

	async function loadRecipes() {
		const res = await fetchRecipesWithError();
		recipes = res.recipes;
		recipesError = res.error !== null;
	}

	function openLog(slot?: MealSlot) {
		logSlot = slot;
		showLog = true;
	}

	function onLogged() {
		showLog = false;
		void load({ quiet: true });
	}

	/// Focus falls to the body when the control it was on has left the page: a
	/// deleted row, or one that moved to another meal.
	async function keepFocus(id: string) {
		await tick();
		if (document.activeElement !== document.body) return;
		const el = document.getElementById(id);
		if (el && el.tabIndex < 0) el.tabIndex = -1;
		el?.focus();
	}

	/// The neighbour's own delete button, or the day's heading once the last
	/// row takes its card with it.
	function focusAfterRemoving(rows: { id: string }[], id: string, prefix: string): string {
		const at = rows.findIndex((r) => r.id === id);
		const neighbour = rows[at + 1] ?? rows[at - 1];
		return neighbour ? `${prefix}-${neighbour.id}` : 'day-heading';
	}

	async function addUsual(entry: FoodEntry, slot: MealSlot) {
		const key = `${slot}:${foodKey(entry.item_name)}`;
		if (addingUsual.has(key)) return;
		addingUsual.add(key);
		const day = viewDate;
		try {
			const created = await createFoodEntry({
				...repeatEntry(entry, slot),
				started_at: entryTimestampFor(day, new Date()),
			});
			noteModalityData('nutrition');
			showToast(m('nutrition.foodAdded', { item: entry.item_name }), 'success');
			// Shown before the reload answers, so the button is ticked by the time
			// it can be pressed again.
			if (day === viewDate) {
				dayEntries = [...dayEntries, created];
				void load({ quiet: true });
			}
		} catch (e) {
			if (isFoodConsentRequiredError(e)) foodConsentAbsent = true;
			else showToast(m('nutrition.addFailed', { error: errorCopy(e, m, 'nutrition.addFailed') }), 'error');
		} finally {
			addingUsual.delete(key);
		}
	}

	async function onEdited(id: string) {
		if (editing?.id === id) editing = null;
		await load({ quiet: true });
		await keepFocus(`food-${id}`);
	}

	function entriesAt(slot: MealSlot): FoodEntry[] {
		return entries.filter((e) => (e.meal_slot ?? 'snack') === slot);
	}

	function mealActions(slot: MealSlot): ActionMenuItem[] {
		return [
			{
				id: 'meal',
				label: m('nutrition.saveAsMeal'),
				description: m('nutrition.saveAsMealDescription'),
				icon: 'bookmark_add',
				testid: 'save-as-meal',
				onSelect: () => {
					mealEntries = entriesAt(slot);
					mealName = '';
					showSaveMeal = true;
				},
			},
			{
				id: 'recipe',
				label: m('nutrition.saveAsRecipe'),
				description: m('nutrition.saveAsRecipeDescription'),
				icon: 'restaurant',
				testid: 'save-as-recipe',
				onSelect: () => {
					mealEntries = entriesAt(slot);
					recipeName = '';
					recipeServings = servingsBounds.min;
					showSaveRecipe = true;
				},
			},
		];
	}

	/// Navigate the diary to `iso`. Today keeps the bare `/nutrition` URL so the
	/// canonical entry point never carries a redundant query string.
	function goToDay(iso: string): Promise<void> {
		const target = isDiaryToday(iso, new Date())
			? '/nutrition'
			: `/nutrition?${DIARY_DATE_PARAM}=${iso}`;
		return goto(target, { reset: false });
	}

	let prevDayBtn = $state<HTMLButtonElement | null>(null);

	async function stepForward() {
		const last = latestDay ?? todayIso;
		const next = stepDiaryDate(viewDate, 1, new Date(), last);
		// Landing on the last day disables the button that was just pressed, which
		// would drop focus to the document body. Hand it to its sibling instead.
		const willDisable = next === last;
		await goToDay(next);
		if (willDisable) prevDayBtn?.focus();
	}

	/// Same reason as `stepForward`: the Today button unmounts on arrival.
	async function goToToday() {
		await goToDay(todayIso);
		prevDayBtn?.focus();
	}

	async function saveMeal() {
		if (savingMeal || mealEntries.length === 0) return;
		savingMeal = true;
		try {
			const draft = templateFromEntries(mealName, mealEntries);
			await createMealTemplate({
				name: draft.name,
				meal_slot: draft.mealSlot,
				items: draft.items.map((it) => ({
					position: it.position,
					item_name: it.itemName,
					meal_slot: it.mealSlot,
					calories: it.calories,
					protein_g: it.proteinG,
					carbs_g: it.carbsG,
					fat_g: it.fatG,
					external_id: it.externalId,
				})),
			});
			showToast(m('nutrition.templateSaved'), 'success');
			showSaveMeal = false;
			mealName = '';
			await loadTemplates();
		} catch (e) {
			showToast(m('nutrition.templateSaveFailed', { error: errorCopy(e, m, 'nutrition.templateSaveFailed') }), 'error');
		} finally {
			savingMeal = false;
		}
	}

	function openPlanEditor(seed: PlanDraft | null) {
		planSeed = seed;
		showPlanEditor = true;
	}

	async function followPlan(plan: NutritionPlan) {
		if (followingPlanId) return;
		followingPlanId = plan.id;
		try {
			await followNutritionPlan(plan.id, todayIso, assignments);
			showToast(m('nutrition.plan.followed', { name: plan.title }), 'success');
		} catch (e) {
			showToast(m('nutrition.plan.followFailed', { error: errorCopy(e, m, 'nutrition.plan.followFailed') }), 'error');
		} finally {
			followingPlanId = null;
		}
		await load();
	}

	async function onPlanSaved(plan: NutritionPlan, follow: boolean) {
		showPlanEditor = false;
		if (follow) {
			await followPlan(plan);
			return;
		}
		showToast(m('nutrition.plan.saved'), 'success');
		await load();
	}

	async function logTemplate(t: MealTemplateSummary) {
		if (loggingTemplateId) return;
		loggingTemplateId = t.id;
		try {
			const detail = await fetchMealTemplateDetail(t.id);
			if (!detail) throw new Error('not found');
			const n = await logMealTemplate(detail, {
				startedAt: entryTimestampFor(viewDate, new Date()),
			});
			showToast(m('nutrition.templateLogged', { n, name: t.name }), 'success');
			await load({ quiet: true });
		} catch (e) {
			if (isFoodConsentRequiredError(e)) foodConsentAbsent = true;
			else showToast(m('nutrition.templateLogFailed', { error: errorCopy(e, m, 'nutrition.templateLogFailed') }), 'error');
		} finally {
			loggingTemplateId = null;
		}
	}

	/// Where a confirmed delete leaves focus: the dialog hands it on, since the
	/// button that opened it goes with its row.
	let focusAfterDelete = '';
	const afterDelete = () => document.getElementById(focusAfterDelete);

	async function removeTemplate(choice: DeleteChoice): Promise<DeleteOutcome> {
		const t = confirmDeleteTemplate;
		if (!t) throw new Error('no saved meal to delete');
		const outcome = await deleteMealTemplate(t.id, choice);
		focusAfterDelete = focusAfterRemoving(templates, t.id, 'delete-template');
		templates = templates.filter((x) => x.id !== t.id);
		return outcome;
	}

	async function saveRecipe() {
		if (savingRecipe || mealEntries.length === 0) return;
		savingRecipe = true;
		try {
			const draft = recipeFromEntries(recipeName, mealEntries);
			await createRecipe({
				name: draft.name,
				servings: Math.min(
					Math.max(recipeServings, servingsBounds.min),
					servingsBounds.max,
				),
				meal_slot: draft.mealSlot,
				ingredients: draft.ingredients.map((it) => ({
					position: it.position,
					item_name: it.itemName,
					quantity: it.quantity,
					calories: it.calories,
					protein_g: it.proteinG,
					carbs_g: it.carbsG,
					fat_g: it.fatG,
					external_id: it.externalId,
				})),
			});
			showToast(m('nutrition.recipeSaved'), 'success');
			showSaveRecipe = false;
			recipeName = '';
			recipeServings = servingsBounds.min;
			await loadRecipes();
		} catch (e) {
			showToast(m('nutrition.recipeSaveFailed', { error: errorCopy(e, m, 'nutrition.recipeSaveFailed') }), 'error');
		} finally {
			savingRecipe = false;
		}
	}

	async function logRecipeEntry(r: RecipeSummary) {
		if (loggingRecipeId) return;
		loggingRecipeId = r.id;
		try {
			const detail = await fetchRecipeDetail(r.id);
			if (!detail) throw new Error('not found');
			const n = await logRecipe(detail, {
				startedAt: entryTimestampFor(viewDate, new Date()),
			});
			showToast(m('nutrition.recipeLogged', { n, name: r.name }), 'success');
			await load({ quiet: true });
		} catch (e) {
			if (isFoodConsentRequiredError(e)) foodConsentAbsent = true;
			else showToast(m('nutrition.recipeLogFailed', { error: errorCopy(e, m, 'nutrition.recipeLogFailed') }), 'error');
		} finally {
			loggingRecipeId = null;
		}
	}

	async function removeRecipe(choice: DeleteChoice): Promise<DeleteOutcome> {
		const r = confirmDeleteRecipe;
		if (!r) throw new Error('no recipe to delete');
		const outcome = await deleteRecipe(r.id, choice);
		focusAfterDelete = focusAfterRemoving(recipes, r.id, 'delete-recipe');
		recipes = recipes.filter((x) => x.id !== r.id);
		return outcome;
	}

	// Water lives on the account (decisions § 3121). The page is behind the
	// sign-in guard, so there is no signed-out count to keep.
	let water: WaterDays | null = null;
	let waterUserId: string | null = null;

	function openWater(userId: string): WaterDays {
		if (water && waterUserId === userId) return water;
		waterByDay = {};
		waterUserId = userId;
		const opened: WaterDays = new WaterDays({
			userId,
			store: localStore(),
			now: () => new Date(),
			newId: () => crypto.randomUUID(),
			read: async (day) => (await fetchWaterIntake(day)) ?? 0,
			moveFirst: async () => {
				const store = localStore();
				if (store) await moveDeviceWater(store, userId, importDeviceWater);
			},
			adjust: async (tap) => {
				try {
					return await adjustWaterIntake(userId, tap.day, tap.delta_ml, tap.id);
				} catch (e) {
					console.warn('water tap not saved', e);
					throw e;
				}
			},
			exclusive: (send) => withTabLock(navigator.locks, waterQueueKey(userId), send),
			onchange: (day, view) => {
				if (waterUserId === userId) waterByDay[day] = view;
			},
			onlost: () => showToast(m('nutrition.waterSaveFailed'), 'error'),
		});
		water = opened;
		return opened;
	}

	function sendWater() {
		void water?.send();
	}

	async function loadWater(day: string) {
		const userId = auth.user?.id;
		if (!userId) return;
		const store = localStore();
		if (store) {
			try {
				await moveDeviceWater(store, userId, importDeviceWater);
			} catch (e) {
				console.warn('water move failed', e);
			}
		}
		try {
			await openWater(userId).load(day);
		} catch (e) {
			console.warn('water read failed', e);
		}
	}

	function addWater() {
		void water?.change(viewDate, WATER_UNIT_ML);
	}
	function removeWater() {
		if (!waterMl) return;
		void water?.change(viewDate, -WATER_UNIT_ML);
	}

	// A logged entry is the app's most frequently deleted row and is
	// re-typed in seconds, so it takes the undo path rather than a modal:
	// the delete is deferred, not confirmed. The saved-meal and recipe
	// deletes below keep their confirms — those are authored, reusable
	// artefacts, deleted rarely.
	function removeEntry(entry: FoodEntry) {
		const slot = entry.meal_slot ?? 'snack';
		const rows = entriesAt(slot);
		const at = rows.findIndex((e) => e.id === entry.id);
		const neighbour = rows[at + 1] ?? rows[at - 1];
		removedIds = [...removedIds, entry.id];
		void keepFocus(neighbour ? `food-${neighbour.id}` : `add-to-${slot}`);
		deferDestructive({
			message: m('nutrition.entryRemoved', { item: entry.item_name }),
			commit: async () => {
				if ((await deleteFoodEntry(entry.id)) === 'trashed') toastMovedToTrash('food', entry.item_name);
			},
			restore: () => {
				removedIds = removedIds.filter((id) => id !== entry.id);
				void keepFocus(`food-${entry.id}`);
			},
			onCommitError: (e) =>
				showToast(
					m('nutrition.deleteFailed', { error: errorCopy(e, m, 'nutrition.deleteFailed') }),
					'error',
				),
		});
	}

	// Ring geometry — circumference of an r=26 circle.
	const R = 26;
	const CIRC = 2 * Math.PI * R;
	type RingDef = {
		key: MacroKind;
		label: string;
		consumed: number;
		target: number | null;
		unit: string;
		color: string;
	};
	// A plan governing the viewed day replaces the computed target outright;
	// a macro it leaves unprescribed has no target that day.
	// When the day's workouts could not be read, a target the plan sets
	// differently for a training day is neither figure: it is withheld, and
	// the day is not scored.
	const planDay = $derived(
		governingPlan
			? planDayTargets(planTargetsOf(governingPlan), exerciseUnknown ? null : isTrainingDay)
			: null,
	);
	const prescribed = $derived(planDay?.judged ?? null);
	const dayTargets = $derived<{
		calories: number | null;
		proteinG: number | null;
		carbsG: number | null;
		fatG: number | null;
	} | null>(planDay?.targets ?? targets);
	const adherence = $derived(nutritionAdherence(prescribed, consumed));
	const trainingOverrideApplies = $derived(
		prescribed?.isTrainingDay === true &&
			governingPlan !== null &&
			(governingPlan.training_calories !== null || governingPlan.training_carbs_g !== null),
	);
	const planSeedFromToday = $derived(bodyInput ? planDraftFromTargets(bodyInput) : null);
	const rings = $derived<RingDef[]>([
		{ key: 'calories', label: m('nutrition.calories'), consumed: consumed.calories, target: dayTargets?.calories ?? null, unit: 'kcal', color: 'var(--color-primary)' },
		{ key: 'protein', label: m('nutrition.protein'), consumed: consumed.proteinG, target: dayTargets?.proteinG ?? null, unit: 'g', color: 'var(--color-accent-cyan)' },
		{ key: 'carbs', label: m('nutrition.carbs'), consumed: consumed.carbsG, target: dayTargets?.carbsG ?? null, unit: 'g', color: 'var(--color-secondary)' },
		{ key: 'fat', label: m('nutrition.fat'), consumed: consumed.fatG, target: dayTargets?.fatG ?? null, unit: 'g', color: 'var(--color-warning)' },
	]);
	const dayBudget = $derived(
		dayTargets
			? {
					calories: macroBudget(consumed.calories, dayTargets.calories, 'calories'),
					protein: macroBudget(consumed.proteinG, dayTargets.proteinG, 'protein'),
					carbs: macroBudget(consumed.carbsG, dayTargets.carbsG, 'carbs'),
					fat: macroBudget(consumed.fatG, dayTargets.fatG, 'fat'),
				}
			: null,
	);
	// The arc clamps at full, so an over day is invisible without this.
	const calorieBudget = $derived(dayBudget?.calories ?? null);
	const waterTargetMl = $derived(hydrationTargetMl(weightKg, exerciseMinutes));
	const waterBudget = $derived(hydrationBudget(waterMl ?? 0, waterTargetMl));
	const nutrientBudgets = $derived(
		extendedNutrientBudgets(entries, extendedNutrientTargets(targets, exerciseMinutes)),
	);
	const hasAnyData = $derived(entries.length > 0 || weekDays.some((d) => d.calories > 0));
	const weekSummary = $derived(
		weeklyIntakeSummary(weekDays.map((d) => d.calories), dayTargets?.calories ?? null),
	);
	const proteinSummary = $derived(
		weeklyProteinSummary(weekDays.map((d) => d.protein), dayTargets?.proteinG ?? null),
	);
	// The 7-day chart plots one metric at a time. Both series (calories +
	// protein) are already collected per day and each has its own logged-day
	// average (weekSummary / proteinSummary) and target, so the toggle only
	// re-selects which one the bars, value labels, avg line and goal line draw.
	let trendMetric = $state<'calories' | 'protein'>('calories');
	const trendSeries = $derived.by(() => {
		if (trendMetric === 'protein') {
			return {
				values: weekDays.map((d) => d.protein),
				avg: proteinSummary.avgProteinG,
				goal: dayTargets?.proteinG ?? null,
				unit: 'g',
				avgLabel: m('nutrition.trendAvgProtein', { n: proteinSummary.avgProteinG }),
			};
		}
		return {
			values: weekDays.map((d) => d.calories),
			avg: weekSummary.avgCalories,
			goal: dayTargets?.calories ?? null,
			unit: 'kcal',
			avgLabel: m('nutrition.trendAvgCalories', { n: weekSummary.avgCalories }),
		};
	});
	// Bars + the avg/goal reference lines share one scale; include the goal so
	// its line stays on-chart even when no logged day reaches it.
	const trendMax = $derived(
		Math.max(1, ...trendSeries.values, trendSeries.goal ?? 0),
	);

	const isViewingToday = $derived(viewDate === todayIso);
	const canGoForward = $derived(viewDate < (latestDay ?? todayIso));
	const dayLabel = $derived(
		isViewingToday
			? m('dash.today')
			: viewDate === yesterdayIso
				? m('nutrition.day.yesterday')
				: formatDate(viewDate),
	);
</script>

<svelte:window ononline={sendWater} onstorage={(e) => water?.storageChanged(e.key, e.oldValue)} />

<svelte:head><title>{m('nutrition.heading')} — Threkir</title></svelte:head>

<div class="page">
	<PageHeader flush title={m('nutrition.heading')}>
		{#snippet actions()}
			<button class="btn btn-primary" type="button" onclick={() => openLog()} data-testid="log-food">{m('nutrition.logFood')}</button>
		{/snippet}
	</PageHeader>

	<div class="live-region" role="status">
		{#if foodConsentAbsent}
			<HealthConsentNotice testid="food-consent-notice" message={m('healthConsent.foodNeedsConsent')} />
		{/if}
	</div>
	{#if foodConsentAbsent}
		<!-- Said in the live region above. -->
	{/if}

	<div class="day-bar">
		<div class="day-row">
			<nav class="day-nav" aria-label={m('nutrition.day.navLabel')}>
				<button
					bind:this={prevDayBtn}
					class="icon-btn day-step"
					type="button"
					onclick={() => void goToDay(stepDiaryDate(viewDate, -1, new Date()))}
					aria-label={m('nutrition.day.previous')}
					data-testid="diary-prev-day"
				>
					<span class="material-symbols" aria-hidden="true">chevron_left</span>
				</button>
				<span class="day-label" aria-live="polite" data-testid="diary-day">{dayLabel}</span>
				<button
					class="icon-btn day-step"
					type="button"
					disabled={!canGoForward}
					onclick={() => void stepForward()}
					aria-label={m('nutrition.day.next')}
					data-testid="diary-next-day"
				>
					<span class="material-symbols" aria-hidden="true">chevron_right</span>
				</button>
				{#if !isViewingToday}
					<button
						class="btn btn-outline btn-sm"
						type="button"
						onclick={() => void goToToday()}
						data-testid="diary-today"
					>{m('dash.today')}</button>
				{/if}
			</nav>
			<!-- Ungated on purpose: Targets is this surface's entry point to the
			     number every ring is measured against, so a user with none yet is
			     exactly who needs to reach it (multi_modal.md, §63 amendment). -->
			<a class="btn btn-secondary btn-sm" href="/nutrition/targets" data-testid="nutrition-targets-link">
				<span class="material-symbols" aria-hidden="true">flag</span>
				{m('nutrition.targets.link')}
			</a>
		</div>
		{#if !isViewingToday}
			<p class="section-hint" data-testid="diary-backfill-hint">
				<span class="material-symbols hint-icon" aria-hidden="true">history</span>
				{m('nutrition.day.backfillHint')}
			</p>
		{/if}
	</div>

	{#if loading}
		<div class="skeleton-stack" aria-hidden="true">
			<SkeletonBlock height="12rem" radius="var(--radius-lg)" />
			<SkeletonBlock height="5.5rem" radius="var(--radius-lg)" />
			<SkeletonBlock height="16rem" radius="var(--radius-lg)" />
		</div>
		<p class="visually-hidden" role="status">{m('nutrition.loading')}</p>
	{:else if loadError !== null}
		<div class="load-error-banner" role="alert" data-testid="nutrition-load-error">
			<span class="material-symbols" aria-hidden="true">error</span>
			<div>
				<strong>{m('nutrition.loadFailed')}</strong>
				{#if loadError}<span class="load-error-detail">{loadError}</span>{/if}
			</div>
			<button class="btn btn-outline" type="button" onclick={handsFocus(() => load(), ['[data-testid="nutrition-load-error"] button', '#main-content h1'])}>{m('nutrition.retry')}</button>
		</div>
	{:else}
		<section class="card-elevated rings-card" data-testid="macro-rings">
			{#if dayTargets && dayTargets.calories !== null && calorieBudget}
				<SectionHeader label={dayLabel} class="nutrition-card-head">
					{#snippet trailing()}
						<div class="budget-head">
							<span class="card-meta">{consumed.calories} / {dayTargets.calories} kcal</span>
							{#if calorieBudget.exceeded}
								<span class="budget-chip budget-over" data-testid="calorie-budget">{m('nutrition.over', { n: calorieBudget.over })}</span>
							{:else if calorieBudget.remaining === 0}
								<span class="budget-chip budget-on" data-testid="calorie-budget">{m('nutrition.onTarget')}</span>
							{:else}
								<span class="budget-chip budget-left" data-testid="calorie-budget">{m('nutrition.remaining', { n: calorieBudget.remaining ?? 0 })}</span>
							{/if}
						</div>
					{/snippet}
				</SectionHeader>
			{/if}
			<div class={['rings', { 'rings-untargeted': !dayTargets }]}>
				{#each rings as r (r.key)}
					{const frac = $derived(ringFraction(r.consumed, r.target))}
					{const pct = $derived(frac !== null ? Math.round(frac * 100) : null)}
					{const b = $derived(dayBudget ? dayBudget[r.key] : null)}
					<div
						class={[
							'ring',
							{
								'ring-hero': r.key === 'calories',
								'ring-over': b?.exceeded,
								'ring-reached': b?.reached,
							},
						]}
						role="group"
						aria-label={m('common.labelValue', {
							label: r.label,
							value:
								r.target !== null
									? m('nutrition.ringAriaOfTarget', { consumed: r.consumed, target: r.target, unit: r.unit })
									: `${r.consumed} ${r.unit}`,
						})}
					>
						<div class="ring-dial" style={`--ring-color: ${b?.exceeded ? 'var(--color-danger)' : r.color}`}>
							<svg viewBox="0 0 64 64" aria-hidden="true">
								<circle class="ring-bg" cx="32" cy="32" r={R} stroke-width="7" fill="none" />
								{#if frac !== null}
									<circle
										class="ring-fg"
										cx="32" cy="32" r={R} stroke-width="7" fill="none"
										stroke-dasharray={`${frac * CIRC} ${CIRC}`}
										transform="rotate(-90 32 32)"
									/>
								{/if}
							</svg>
							<div class="ring-text">
								<span class="ring-val">{r.consumed}</span>
								{#if r.target !== null}<span class="ring-target">/ {r.target}</span>{/if}
							</div>
						</div>
						<span class="ring-label">{r.label}</span>
						{#if b?.exceeded}
							<span class="ring-pct ring-pct-over" aria-label={m('nutrition.macroOver', { n: b.over })}>+{b.over}</span>
						{:else if b?.reached}
							<span class="ring-pct ring-pct-reached" aria-label={m('nutrition.macroReached')}><span class="material-symbols" aria-hidden="true">check</span>{pct}%</span>
						{:else if pct !== null}
							<span class="ring-pct">{pct}%</span>
						{:else}
							<span class="ring-pct ring-pct-empty">{r.unit}</span>
						{/if}
					</div>
				{/each}
			</div>
			{#if exerciseUnknown}
				<div class="exercise-unknown" role="alert" data-testid="exercise-load-failed">
					<span class="material-symbols" aria-hidden="true">error</span>
					<span>{m('nutrition.workoutsLoadFailed')}</span>
					<button
						class="btn btn-outline btn-sm"
						type="button"
						aria-disabled={exerciseRetrying}
						onclick={handsFocus(retryExercise, ['[data-testid="exercise-retry"]', '#main-content h1'])}
						data-testid="exercise-retry"
					>{m('nutrition.retry')}</button>
				</div>
			{:else if !prescribed && targets && targets.exerciseKcal > 0}
				<p class="goal-breakdown" data-testid="goal-breakdown">
					<span class="material-symbols breakdown-icon" aria-hidden="true">local_fire_department</span>
					{m(isViewingToday ? 'nutrition.goalBreakdown' : 'nutrition.day.goalBreakdown', {
						base: targets.baseCalories,
						exercise: targets.exerciseKcal,
					})}
				</p>
			{/if}
			{#if governingPlan}
				<p class="plan-strip" data-testid="plan-following">
					<span class="material-symbols hint-icon" aria-hidden="true">target</span>
					<a href={`/nutrition/plans/${governingPlan.id}`}>{m('nutrition.plan.followingNamed', { name: governingPlan.title })}</a>
					{#if trainingOverrideApplies}
						<span class="plan-training" data-testid="plan-training-day">{m('nutrition.plan.trainingDayApplied')}</span>
					{/if}
				</p>
			{:else if isViewingToday && targets}
				<p class="plan-strip">
					<button
						class="btn btn-outline btn-sm"
						type="button"
						onclick={() => openPlanEditor(planSeedFromToday)}
						data-testid="save-as-plan"
					>
						<span class="material-symbols" aria-hidden="true">target</span>
						{m('nutrition.plan.saveAsPlan')}
					</button>
				</p>
			{/if}
			{#if bodyUnknown}
				<div class="exercise-unknown" role="alert" data-testid="body-load-failed">
					<span class="material-symbols" aria-hidden="true">error</span>
					<span>{m('nutrition.bodyLoadFailed')}</span>
					<button
						class="btn btn-outline btn-sm"
						type="button"
						aria-disabled={exerciseRetrying}
						onclick={handsFocus(retryExercise, ['[data-testid="body-retry"]', '#main-content h1'])}
						data-testid="body-retry"
					>{m('nutrition.retry')}</button>
				</div>
			{:else if !dayTargets}
				<div class="no-targets" data-testid="no-targets">
					<p class="section-hint">
						<span class="material-symbols hint-icon" aria-hidden="true">info</span>
						{m('nutrition.noTargets')}
					</p>
					<div class="no-targets-actions">
						<a class="btn btn-secondary btn-sm" href="/settings/body#body-metrics" data-testid="add-body-metrics">
							<span class="material-symbols" aria-hidden="true">straighten</span>
							{m('nutrition.addBodyMetrics')}
						</a>
						{#if isViewingToday}
							<button
								class="btn btn-outline btn-sm"
								type="button"
								onclick={() => openPlanEditor(null)}
								data-testid="plan-from-scratch"
							>{m('nutrition.plan.fromScratch')}</button>
						{/if}
					</div>
				</div>
			{/if}
		</section>

		{#if adherence}
			<NutritionAdherencePanel {adherence} isToday={isViewingToday} />
		{/if}

		<section class="card-elevated meals-card">
			<SectionHeader id="day-heading" label={dayLabel} class="nutrition-card-head">
				{#snippet trailing()}
					{#if entries.length === 0 || knownCalories(entries) !== null}<span class="card-meta">{consumed.calories} kcal</span>{/if}
				{/snippet}
			</SectionHeader>
			{#if entries.length === 0}
				<p class="meals-empty" data-testid="macro-rings-empty">{isViewingToday ? m('nutrition.empty') : m('nutrition.day.emptyPast')}</p>
			{/if}
			<div class="meal-groups">
				{#each meals as g (g.slot)}
					{const slotName = $derived(m(`nutrition.slot_${g.slot}`))}
					<div class="meal-group" data-testid={`meal-${g.slot}`}>
						<div class="meal-head">
							<a class="meal-head-link" href={`/nutrition/${viewDate}/${g.slot}`}>
								<h3>{slotName}</h3>
								<span class="meal-kcal">{#if g.calories !== null}{g.calories} kcal{/if}<span class="material-symbols meal-chevron" aria-hidden="true">chevron_right</span></span>
							</a>
							{#if g.entries.length > 0}
								<ActionMenu
									iconOnly
									icon="more_horiz"
									label={m('nutrition.mealMenu', { meal: slotName })}
									items={mealActions(g.slot)}
									testid={`meal-menu-${g.slot}`}
								/>
							{/if}
							<button
								id={`add-to-${g.slot}`}
								class="icon-btn meal-add"
								type="button"
								onclick={() => openLog(g.slot)}
								aria-label={m('nutrition.addToMeal', { meal: slotName })}
								data-testid={`add-to-${g.slot}`}
							>
								<span class="material-symbols" aria-hidden="true">add</span>
							</button>
						</div>
						{#if g.usual.length > 0}
							<div class="usual-foods" data-testid={`usual-${g.slot}`}>
								{#each g.usual as u (u.id)}
									{const added = $derived(g.eaten.has(foodKey(u.item_name)))}
									{const busy = $derived(addingUsual.has(`${g.slot}:${foodKey(u.item_name)}`))}
									{const facts = $derived([
										u.calories === null ? null : `${Math.round(u.calories)} kcal`,
										u.is_estimate ? m('nutrition.estimate') : null,
										added ? m('nutrition.usualAdded') : null,
									].filter((f) => f !== null))}
									<button
										class={[
											'btn btn-outline btn-sm usual-food',
											{ 'usual-food-added': added },
										]}
										type="button"
										aria-disabled={added}
										aria-busy={busy}
										onclick={() => {
											if (!added) void addUsual(u, g.slot);
										}}
										aria-label={added
											? m('nutrition.foodAdded', { item: u.item_name })
											: m('nutrition.addUsual', { item: u.item_name, meal: slotName })}
										aria-describedby={facts.length > 0 ? `usual-${g.slot}-${u.id}` : undefined}
									>
										<span class="material-symbols" aria-hidden="true">{added ? 'check' : 'add'}</span>
										<span class="usual-text">
											<span class="usual-name">{u.item_name}</span>
											{#if facts.length > 0}<span class="usual-facts" id={`usual-${g.slot}-${u.id}`}>{facts.join(' · ')}</span>{/if}
										</span>
									</button>
								{/each}
							</div>
						{/if}
						{#if g.entries.length > 0}
							<ul class="meal-list">
								{#each g.entries as e (e.id)}
									<li>
										<button
											id={`food-${e.id}`}
											class="item-edit"
											type="button"
											onclick={() => (editing = e)}
											aria-label={m('common.labelValue', { label: m('nutrition.editTitle'), value: e.item_name })}
											aria-describedby={`food-${e.id}-facts`}
										>
											<span class="item-name">{e.item_name}</span>
											<span class="item-facts" id={`food-${e.id}-facts`}>
												<span class="item-macros">
													{#if e.is_estimate}<span class="estimate-badge" title={m('nutrition.estimateHint')} data-testid="food-estimate">{m('nutrition.estimate')}</span>{/if}
													{#if e.protein_g}<span class="macro-chip macro-p">{e.protein_g}g P</span>{/if}
													{#if e.carbs_g}<span class="macro-chip macro-c">{e.carbs_g}g C</span>{/if}
													{#if e.fat_g}<span class="macro-chip macro-f">{e.fat_g}g F</span>{/if}
												</span>
												{#if e.calories !== null}<span class="item-kcal-wrap"><span class="item-kcal">{Math.round(e.calories)}</span><span class="item-kcal-unit">kcal</span></span>{/if}
											</span>
										</button>
										<button class="icon-btn" type="button" onclick={() => removeEntry(e)} aria-label={`${m('nutrition.delete')} ${e.item_name}`}>
											<span class="material-symbols" aria-hidden="true">close</span>
										</button>
									</li>
								{/each}
							</ul>
						{/if}
					</div>
				{/each}
			</div>
		</section>

		{#if templatesError}
			<section class="card-elevated templates-card" data-testid="templates-error">
				<SectionHeader label={m('nutrition.templates')} class="nutrition-card-head" />
				<p class="section-hint">
					<span class="material-symbols hint-icon" aria-hidden="true">error</span>
					{m('nutrition.templatesLoadFailed')}
					<button class="btn btn-outline btn-sm" type="button" onclick={handsFocus(loadTemplates, '[data-testid="meal-templates"] h2')}>{m('nutrition.templatesRetry')}</button>
				</p>
			</section>
		{:else if templates.length > 0}
			<section class="card-elevated templates-card" data-testid="meal-templates">
				<SectionHeader label={m('nutrition.templates')} class="nutrition-card-head" />
				<ul class="template-list">
					{#each templates as t (t.id)}
						<li class="template-row">
							<div class="template-main">
								<span class="template-name">{t.name}</span>
								<span class="template-meta">{m('nutrition.templateItems', { n: t.item_count })}</span>
							</div>
							<button
								class="btn btn-primary btn-sm"
								type="button"
								aria-disabled={loggingTemplateId === t.id}
								onclick={() => void logTemplate(t)}
								data-testid="log-template"
							>{m('nutrition.logTemplate')}</button>
							<button
								id={`delete-template-${t.id}`}
								class="icon-btn"
								type="button"
								onclick={() => (confirmDeleteTemplate = t)}
								aria-label={`${m('nutrition.deleteTemplate')} ${t.name}`}
							>
								<span class="material-symbols" aria-hidden="true">delete</span>
							</button>
						</li>
					{/each}
				</ul>
			</section>
		{/if}

		{#if recipesError}
			<section class="card-elevated templates-card" data-testid="recipes-error">
				<SectionHeader label={m('nutrition.recipes')} class="nutrition-card-head" />
				<p class="section-hint">
					<span class="material-symbols hint-icon" aria-hidden="true">error</span>
					{m('nutrition.recipesLoadFailed')}
					<button class="btn btn-outline btn-sm" type="button" onclick={handsFocus(loadRecipes, '[data-testid="recipes"] h2')}>{m('nutrition.templatesRetry')}</button>
				</p>
			</section>
		{:else if recipes.length > 0}
			<section class="card-elevated templates-card" data-testid="recipes">
				<SectionHeader label={m('nutrition.recipes')} class="nutrition-card-head" />
				<ul class="template-list">
					{#each recipes as r (r.id)}
						<li class="template-row">
							<div class="template-main">
								<span class="template-name">{r.name}</span>
								<span class="template-meta">{m('nutrition.recipeMeta', { n: r.ingredient_count, servings: r.servings })}</span>
							</div>
							<button
								class="btn btn-primary btn-sm"
								type="button"
								aria-disabled={loggingRecipeId === r.id}
								onclick={() => void logRecipeEntry(r)}
								data-testid="log-recipe"
							>{m('nutrition.logRecipe')}</button>
							<button
								id={`delete-recipe-${r.id}`}
								class="icon-btn"
								type="button"
								onclick={() => (confirmDeleteRecipe = r)}
								aria-label={`${m('nutrition.deleteRecipe')} ${r.name}`}
							>
								<span class="material-symbols" aria-hidden="true">delete</span>
							</button>
						</li>
					{/each}
				</ul>
			</section>
		{/if}

		{const drunkPips = $derived(Math.round((waterMl ?? 0) / WATER_UNIT_ML))}
		{const pipCount = $derived(Math.max(8, Math.round(waterTargetMl / WATER_UNIT_ML), drunkPips))}
		<section class="card-elevated water-card">
			<SectionHeader label={m('nutrition.water')} class="nutrition-card-head">
				{#snippet trailing()}
					<div class="budget-head" aria-live="polite">
						{#if waterMl !== null}
							<span class="water-amount">{litres(waterMl)}{#if !bodyUnknown}{' '}/ {litres(waterTargetMl)}{/if} L</span>
							{#if !bodyUnknown && waterBudget.reached}
								<span class="budget-chip budget-on" data-testid="water-budget">{m('nutrition.waterGoalReached')}</span>
							{:else if !bodyUnknown}
								<span class="budget-chip budget-left" data-testid="water-budget">{m('nutrition.waterRemaining', { n: litres(waterBudget.remainingMl) })}</span>
							{/if}
						{/if}
					</div>
				{/snippet}
			</SectionHeader>
			{#if waterFailed}
				<p class="section-hint" role="alert" data-testid="water-load-failed">
					<span class="material-symbols hint-icon" aria-hidden="true">error</span>
					{m('nutrition.waterLoadFailed')}
					<button class="btn btn-outline btn-sm" type="button" onclick={handsFocus(() => loadWater(viewDate), '[data-testid="add-water"]')}>{m('nutrition.retry')}</button>
				</p>
			{:else}
				<div class="water-controls">
					<button class="btn btn-outline btn-sm water-btn" type="button" onclick={removeWater} disabled={waterMl === null} aria-label={m('nutrition.waterRemove')}>−</button>
					<div class={[
						'water-pips',
						{ 'water-pips-reached': !bodyUnknown && waterBudget.reached },
					]} aria-hidden="true">
						{#each Array(pipCount) as _, i (i)}
							<span class={['water-pip', { filled: i < drunkPips }]}></span>
						{/each}
					</div>
					<span class="water-units">{drunkPips} × 250 ml</span>
					<button class="btn btn-primary btn-sm water-btn" type="button" onclick={addWater} disabled={waterMl === null} data-testid="add-water" aria-label={m('nutrition.waterAdd')}>＋</button>
				</div>
			{/if}
		</section>

		{#if nutrientBudgets.length > 0}
			<section class="card-elevated nutrients-card" data-testid="nutrients">
				<SectionHeader label={m('nutrition.nutrients')} class="nutrition-card-head" />
				<ul class="nutrient-list">
					{#each nutrientBudgets as n (n.kind)}
						{const label = $derived(m(n.labelKey))}
						{const coverage = $derived(m('nutrition.nutrientPartial', { reported: n.reportedEntries, total: n.totalEntries, nutrient: label }))}
						<li class="nutrient-row" data-testid={`nutrient-${n.kind}`}>
							<span class="nutrient-name">{label}</span>
							<span class="nutrient-amount">
								{#if n.partial}
									<!-- The coverage sentence is repeated as visually-hidden text rather
									     than left in `title` alone: a title tooltip is unreachable by
									     keyboard and inconsistently announced, and it is the one thing
									     qualifying the number beside it. -->
									<span class="nutrient-approx" title={coverage} data-testid={`nutrient-partial-${n.kind}`}>{m('nutrition.nutrientAtLeast')}</span>
									<span class="visually-hidden">{coverage}</span>
								{/if}
								<span class="nutrient-value">{n.consumed}</span>
								{#if n.target !== null}<span class="nutrient-target">/ {n.target}</span>{/if}
								<span class="nutrient-unit">{n.unit}</span>
							</span>
							{#if n.exceeded}
								<span class="budget-chip budget-over" data-testid={`nutrient-state-${n.kind}`}>{m('nutrition.nutrientOver', { n: Math.round((n.consumed - (n.target ?? 0)) * 10) / 10, unit: n.unit })}</span>
							{:else if n.reached}
								<span class="budget-chip budget-on" data-testid={`nutrient-state-${n.kind}`}>{m('nutrition.nutrientReached')}</span>
							{:else if n.remaining !== null}
								<span class="budget-chip budget-left" data-testid={`nutrient-state-${n.kind}`}>{m('nutrition.nutrientLeft', { n: n.remaining, unit: n.unit })}</span>
							{:else if n.target === null}
								<span class="budget-chip budget-untargeted" data-testid={`nutrient-state-${n.kind}`}>{m('nutrition.nutrientUntargeted')}</span>
							{/if}
						</li>
					{/each}
				</ul>
				<p class="section-hint">
					<span class="material-symbols hint-icon" aria-hidden="true">info</span>
					{m('nutrition.nutrientsHint')}
				</p>
			</section>
		{/if}

		{#if hasAnyData}
			<section class="card-elevated trend-card">
				<SectionHeader label={isViewingToday ? m('nutrition.weeklyTrend') : m('nutrition.day.trendEnding', { date: formatDate(viewDate) })} class="nutrition-card-head">
					{#snippet trailing()}
						<div class="trend-meta">
							{#if trendSeries.avg > 0}<span class="card-meta">{trendSeries.avgLabel}</span>{/if}
							{#if weekSummary.deltaPerDay !== null}
								{const delta = $derived(weekSummary.deltaPerDay)}
								{#if delta === 0}
									<span class="week-delta week-delta-on" data-testid="week-delta">{m('nutrition.weekOnGoal')}</span>
								{:else if delta < 0}
									<span class="week-delta week-delta-under" data-testid="week-delta">{m('nutrition.weekUnderGoal', { n: -delta })}</span>
								{:else}
									<span class="week-delta week-delta-over" data-testid="week-delta">{m('nutrition.weekOverGoal', { n: delta })}</span>
								{/if}
							{/if}
							{#if proteinSummary.daysMetGoal !== null}
								<span
									class={[
										'week-delta week-protein',
										{
											'week-delta-on': proteinSummary.daysMetGoal === proteinSummary.loggedDays,
										},
									]}
									data-testid="week-protein"
								>{m('nutrition.weekProtein', { met: proteinSummary.daysMetGoal, total: proteinSummary.loggedDays })}</span>
							{/if}
						</div>
					{/snippet}
				</SectionHeader>
				<div class="trend-toggle" role="group" aria-label={m('nutrition.trendMetric')}>
					<button
						type="button"
						class={['trend-toggle-btn', { active: trendMetric === 'calories' }]}
						aria-pressed={trendMetric === 'calories'}
						onclick={() => (trendMetric = 'calories')}
						data-testid="trend-metric-calories"
					>{m('nutrition.calories')}</button>
					<button
						type="button"
						class={['trend-toggle-btn', { active: trendMetric === 'protein' }]}
						aria-pressed={trendMetric === 'protein'}
						onclick={() => (trendMetric = 'protein')}
						data-testid="trend-metric-protein"
					>{m('nutrition.protein')}</button>
				</div>
				<div class="trend-bars">
					<ul class="visually-hidden" data-testid="trend-text">
						{#each weekDays as d, i (d.iso)}
							<li>{m('common.labelValue', {
								label: d.label,
								value: d.logged
									? `${formatInteger(trendSeries.values[i] ?? 0, currentLocale())} ${trendSeries.unit}`
									: m('nutrition.nothingLogged'),
							})}</li>
						{/each}
					</ul>
					<div class="trend-track" aria-hidden="true">
						{#if trendSeries.avg > 0}
							<div
								class="trend-avg-line"
								style={`bottom: ${Math.round((trendSeries.avg / trendMax) * 100)}%`}
							></div>
						{/if}
						{#if trendSeries.goal}
							<div
								class="trend-goal-line"
								style={`bottom: ${Math.round((trendSeries.goal / trendMax) * 100)}%`}
								title={m('common.labelValue', { label: m('nutrition.goalLine'), value: `${trendSeries.goal} ${trendSeries.unit}` })}
							></div>
						{/if}
						{#each weekDays as d, i (d.iso)}
							{const val = $derived(trendSeries.values[i] ?? 0)}
							<div class={[
								'trend-col',
								{ 'trend-viewed': i === weekDays.length - 1 },
							]}>
								<span class="trend-val">{val > 0 ? val : ''}</span>
								<div
									class="trend-bar"
									style={`height: ${Math.round((val / trendMax) * 100)}%`}
									title={m('common.labelValue', { label: d.label, value: `${val} ${trendSeries.unit}` })}
								></div>
							</div>
						{/each}
					</div>
					<div class="trend-days" aria-hidden="true">
						{#each weekDays as d, i (d.iso)}
							<span class={[
								'trend-day',
								{ 'trend-viewed-day': i === weekDays.length - 1 },
							]}>{d.label}</span>
						{/each}
					</div>
				</div>
			</section>
		{/if}

		<NutritionPlanLibrary
			{plans}
			followingPlanId={governingPlan?.id ?? null}
			canFollow={isViewingToday}
			busyPlanId={followingPlanId}
			onfollow={(p) => void followPlan(p)}
			onnew={() => openPlanEditor(null)}
		/>
	{/if}
</div>

<Modal
	open={showLog}
	title={isViewingToday
		? m('nutrition.logHeading')
		: m('nutrition.day.logHeadingFor', { date: dayLabel })}
	narrow
	onclose={() => logPanel?.requestClose(() => (showLog = false))}
>
	<LogFoodPanel
		bind:this={logPanel}
		oncreated={onLogged}
		onadded={() => void load({ quiet: true })}
		diaryDate={viewDate}
		initialSlot={logSlot}
	/>
</Modal>

<Modal open={editing !== null} title={m('nutrition.editTitle')} narrow onclose={() => editor?.requestClose()}>
	{#if editing}
		{const id = $derived(editing.id)}
		<FoodEntryEditor bind:this={editor} entry={editing} onsaved={() => void onEdited(id)} oncancel={() => (editing = null)} />
	{/if}
</Modal>

<Modal
	open={showPlanEditor}
	title={planSeed ? m('nutrition.plan.saveAsPlanTitle') : m('nutrition.plan.newTitle')}
	narrow
	onclose={() => (showPlanEditor = false)}
>
	{#if showPlanEditor}
		<MealPlanEditor
			seed={planSeed}
			offerFollow={isViewingToday}
			onsaved={(plan, follow) => void onPlanSaved(plan, follow)}
			oncancel={() => (showPlanEditor = false)}
		/>
	{/if}
</Modal>

<Modal open={showSaveMeal} title={m('nutrition.saveAsMealTitle')} narrow onclose={() => (showSaveMeal = false)}>
	<form
		class="editor-form save-meal-form"
		onsubmit={(e) => {
			e.preventDefault();
			void saveMeal();
		}}
	>
		<label class="field">
			<span class="section-label">{m('nutrition.templateName')}</span>
			<input
				type="text"
				bind:value={mealName}
				placeholder={m('nutrition.templateNamePlaceholder')}
				data-testid="meal-name"
			/>
		</label>
		<div class="save-meal-actions">
			<button class="btn btn-outline" type="button" onclick={() => (showSaveMeal = false)}>{m('nutrition.cancel')}</button>
			<button class="btn btn-primary" type="submit" disabled={mealEntries.length === 0} aria-disabled={savingMeal} data-testid="confirm-save-meal">
				{m('nutrition.saveTemplate')}
			</button>
		</div>
	</form>
</Modal>

<DeleteItemDialog
	bind:open={
		() => confirmDeleteTemplate !== null,
		(open) => {
			if (!open) confirmDeleteTemplate = null;
		}
	}
	kind="saved_meal"
	name={confirmDeleteTemplate?.name}
	title={m('nutrition.deleteTemplateTitle')}
	message={m('nutrition.deleteTemplateMessage', { name: confirmDeleteTemplate?.name ?? '' })}
	confirmLabel={m('nutrition.deleteTemplate')}
	failed={(e) => m('nutrition.deleteTemplateFailed', { error: errorCopy(e, m, 'nutrition.deleteTemplateFailed') })}
	deleted={m('nutrition.entryRemoved', { item: confirmDeleteTemplate?.name ?? '' })}
	remove={removeTemplate}
	ondeleted={() => {}}
	returnFocus={afterDelete}
	data-testid="delete-template-dialog"
/>

<Modal open={showSaveRecipe} title={m('nutrition.saveAsRecipeTitle')} narrow onclose={() => (showSaveRecipe = false)}>
	<form
		class="editor-form save-meal-form"
		onsubmit={(e) => {
			e.preventDefault();
			void saveRecipe();
		}}
	>
		<label class="field">
			<span class="section-label">{m('nutrition.recipeName')}</span>
			<input
				type="text"
				bind:value={recipeName}
				placeholder={m('nutrition.recipeNamePlaceholder')}
				data-testid="recipe-name"
			/>
		</label>
		<label class="field">
			<span class="section-label">{m('nutrition.recipeServings')}</span>
			<input
				type="number"
				min={servingsBounds.min}
				max={servingsBounds.max}
				step="0.5"
				bind:value={recipeServings}
				data-testid="recipe-servings"
			/>
		</label>
		<p class="section-hint">{m('nutrition.recipeServingsHint')}</p>
		<div class="save-meal-actions">
			<button class="btn btn-outline" type="button" onclick={() => (showSaveRecipe = false)}>{m('nutrition.cancel')}</button>
			<button class="btn btn-primary" type="submit" disabled={mealEntries.length === 0} aria-disabled={savingRecipe} data-testid="confirm-save-recipe">
				{m('nutrition.saveRecipe')}
			</button>
		</div>
	</form>
</Modal>

<DeleteItemDialog
	bind:open={
		() => confirmDeleteRecipe !== null,
		(open) => {
			if (!open) confirmDeleteRecipe = null;
		}
	}
	kind="recipe"
	name={confirmDeleteRecipe?.name}
	title={m('nutrition.deleteRecipeTitle')}
	message={m('nutrition.deleteRecipeMessage', { name: confirmDeleteRecipe?.name ?? '' })}
	confirmLabel={m('nutrition.deleteRecipe')}
	failed={(e) => m('nutrition.deleteRecipeFailed', { error: errorCopy(e, m, 'nutrition.deleteRecipeFailed') })}
	deleted={m('nutrition.entryRemoved', { item: confirmDeleteRecipe?.name ?? '' })}
	remove={removeRecipe}
	ondeleted={() => {}}
	returnFocus={afterDelete}
	data-testid="delete-recipe-dialog"
/>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
	}
	.day-bar {
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
	}
	.day-row {
		display: flex;
		align-items: center;
		justify-content: space-between;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
	.day-row > a {
		display: inline-flex;
		align-items: center;
		gap: var(--space-2xs);
		text-decoration: none;
	}
	.day-row > a .material-symbols {
		font-size: 1.1rem;
	}
	.day-nav {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
		flex-wrap: wrap;
	}
	/* Ahead of .day-step and .meal-add, which win on order alone. */
	.icon-btn {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		width: var(--tap-target-min);
		height: var(--tap-target-min);
		flex-shrink: 0;
		background: none;
		border: none;
		border-radius: var(--radius-sm);
		cursor: pointer;
		color: var(--color-text-tertiary);
		transition: background var(--transition-fast), color var(--transition-fast);
	}
	.icon-btn .material-symbols { font-size: 1.15rem; }
	.icon-btn:hover { background: var(--color-danger-light); color: var(--color-danger-text); }
	.day-step {
		color: var(--color-text-secondary);
	}
	/* .icon-btn's own hover is the danger tint the delete buttons want; a day
	   step is navigation, so it follows .btn-outline:hover onto primary. */
	.day-step:hover:not(:disabled) {
		background: var(--color-primary-light);
		color: var(--color-primary-text);
	}
	.day-step:disabled {
		opacity: 0.4;
		cursor: default;
	}
	.day-label {
		font-weight: 600;
		min-width: 9rem;
		text-align: center;
	}
	.plan-strip {
		display: flex;
		align-items: center;
		flex-wrap: wrap;
		gap: var(--space-xs) var(--space-sm);
		margin: var(--space-md) 0 0;
		font-size: 0.85rem;
	}
	.plan-strip a {
		font-weight: 600;
	}
	.plan-training {
		color: var(--color-text-secondary);
	}
	.no-targets-actions {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
	.no-targets {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		flex-wrap: wrap;
	}

	:global(.nutrition-card-head) {
		margin-bottom: var(--space-md);
	}
	.card-meta {
		font-size: 0.85rem;
		font-weight: 600;
		color: var(--color-text-secondary);
		font-variant-numeric: tabular-nums;
	}

	/* Macro rings — Calories is the hero (larger dial), the three macros
	   are secondary. Each ring colours its progress arc independently so
	   the four read as distinct metrics at a glance. */
	.rings {
		display: grid;
		grid-template-columns: 1.4fr repeat(3, 1fr);
		gap: var(--space-md);
		align-items: end;
		/* Card fills the page width like its siblings, but the four
		   fixed-size dials stay grouped rather than drifting apart. */
		max-width: 40rem;
	}
	.rings-untargeted { align-items: start; }
	.ring {
		display: flex;
		flex-direction: column;
		align-items: center;
		gap: var(--space-2xs);
	}
	.ring-dial {
		position: relative;
		width: 88px;
		height: 88px;
	}
	.ring-hero .ring-dial { width: 116px; height: 116px; }
	.ring-dial svg { display: block; width: 100%; height: 100%; }
	.ring-bg { stroke: color-mix(in srgb, var(--color-text-tertiary) 18%, transparent); }
	.ring-fg {
		stroke: var(--ring-color, var(--color-primary));
		stroke-linecap: round;
		transition: stroke-dasharray 0.5s ease;
	}
	.ring-text {
		position: absolute;
		inset: 0;
		display: flex;
		flex-direction: column;
		align-items: center;
		justify-content: center;
		line-height: 1.1;
	}
	.ring-val {
		font-weight: 700;
		font-size: 0.95rem;
		color: var(--color-text);
		font-variant-numeric: tabular-nums;
	}
	.ring-hero .ring-val { font-size: 1.45rem; }
	.ring-target {
		font-size: var(--font-size-section-label);
		color: var(--color-text-tertiary);
		font-variant-numeric: tabular-nums;
	}
	.ring-hero .ring-target { font-size: 0.78rem; }
	.ring-label {
		font-size: 0.8rem;
		font-weight: 600;
		color: var(--color-text-secondary);
	}
	.ring-pct {
		font-size: 0.72rem;
		color: var(--color-text-tertiary);
		font-variant-numeric: tabular-nums;
	}
	.ring-pct-empty { text-transform: lowercase; }
	/* Over a ceiling macro (calories / fat): the one ring state worth
	   flagging — the arc already recoloured to danger via --ring-color. */
	.ring-pct-over {
		color: var(--color-danger-text);
		font-weight: 700;
	}
	/* A goal macro (protein / carbs) cleared — a quiet win, never an alert. */
	.ring-pct-reached {
		display: inline-flex;
		align-items: center;
		gap: 1px;
		color: color-mix(in srgb, var(--color-success) 50%, var(--color-text));
		font-weight: 600;
	}
	.ring-pct-reached .material-symbols { font-size: 0.85rem; }

	/* Calorie-budget headline chip — "X left" / "X over" / "On target".
	   The single glanceable answer to "how much can I still eat today". */
	.budget-head {
		display: flex;
		align-items: baseline;
		gap: var(--space-sm);
		flex-wrap: wrap;
		justify-content: flex-end;
	}
	.budget-chip {
		font-size: 0.8rem;
		font-weight: 700;
		padding: 2px 9px;
		border-radius: 9999px;
		font-variant-numeric: tabular-nums;
		white-space: nowrap;
	}
	.budget-left {
		color: var(--color-accent-orange-text);
		background: color-mix(in srgb, var(--color-primary) 14%, transparent);
	}
	.budget-on {
		color: color-mix(in srgb, var(--color-success) 50%, var(--color-text));
		background: color-mix(in srgb, var(--color-success) 16%, transparent);
	}
	.budget-over {
		color: color-mix(in srgb, var(--color-danger) 65%, var(--color-text));
		background: color-mix(in srgb, var(--color-danger) 14%, transparent);
	}

	.section-hint {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
		font-size: 0.85rem;
		color: var(--color-text-secondary);
		margin: var(--space-md) 0 0;
		padding-top: var(--space-md);
		border-top: 1px solid var(--color-border);
	}
	.hint-icon { font-size: 1.1rem; color: var(--color-primary); flex-shrink: 0; }

	/* Dynamic-TDEE breakdown — shown on a day with logged workouts so the
	   raised goal is legible ("base + exercise"), not a mystery jump. */
	.goal-breakdown {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
		font-size: 0.82rem;
		color: var(--color-text-secondary);
		margin: var(--space-md) 0 0;
		padding-top: var(--space-md);
		border-top: 1px solid var(--color-border);
	}
	.exercise-unknown {
		display: flex;
		align-items: center;
		flex-wrap: wrap;
		gap: var(--space-sm);
		font-size: 0.85rem;
		margin: var(--space-md) 0 0;
		padding-top: var(--space-md);
		border-top: 1px solid var(--color-border);
	}
	.exercise-unknown > span:not(.material-symbols) { flex: 1; min-width: 12rem; }
	.exercise-unknown .material-symbols { color: var(--color-danger-text); flex-shrink: 0; }
	.breakdown-icon { font-size: 1.05rem; color: var(--color-warning-text); flex-shrink: 0; }

	/* Water tracker — segmented pips give a glanceable fill level the bare
	   "N × 250 ml" string never conveyed. */
	.water-amount {
		font-size: 1.1rem;
		font-weight: 700;
		color: var(--color-text);
		font-variant-numeric: tabular-nums;
	}
	/* The +/- buttons hold the full tap target, so this row wraps rather
	   than letting them shrink below it. */
	.water-controls {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm) var(--space-md);
	}
	.water-btn {
		min-width: var(--tap-target-min);
		min-height: var(--tap-target-min);
		font-size: 1.1rem;
		line-height: 1;
	}
	.water-pips {
		flex: 1;
		display: flex;
		gap: var(--space-xs);
		min-width: 0;
		flex-wrap: wrap;
	}
	.water-pip {
		flex: 1;
		min-width: var(--space-sm);
		height: 0.6rem;
		border-radius: 9999px;
		background: color-mix(in srgb, var(--color-text-tertiary) 22%, transparent);
		transition: background var(--transition-fast);
	}
	.water-pip.filled { background: var(--color-accent-cyan); }
	.water-pips-reached .water-pip.filled { background: var(--color-success); }
	.water-units {
		color: var(--color-text-secondary);
		font-size: 0.85rem;
		white-space: nowrap;
		font-variant-numeric: tabular-nums;
	}

	.meals-empty {
		margin: 0 0 var(--space-md);
		color: var(--color-text-secondary);
	}

	/* Meal templates — a self-hiding section above the day's meals, mirroring
	   the gym Routines section above the workout list. */
	.template-list {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
	}
	.template-row {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-sm) 0;
		border-bottom: 1px solid var(--color-bg-secondary);
	}
	.template-row:last-child { border-bottom: none; }
	/* Not `disabled`, which would drop the focus it was pressed with. */
	.template-row .btn[aria-disabled='true'] { opacity: 0.6; cursor: not-allowed; }
	.template-main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: var(--space-2xs); }
	.template-name {
		font-size: 0.95rem;
		font-weight: 600;
		color: var(--color-text);
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.template-meta {
		color: var(--color-text-secondary);
		font-size: 0.8rem;
		font-variant-numeric: tabular-nums;
	}

	/* Extended nutrients — rows, not rings: the four headline macros own the
	   rings and a second ring stack would read as equal-weight. */
	.nutrient-list {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	.nutrient-row {
		display: grid;
		grid-template-columns: 1fr auto auto;
		align-items: baseline;
		gap: var(--space-sm) var(--space-md);
	}
	.nutrient-name {
		font-size: 0.9rem;
		color: var(--color-text);
	}
	.nutrient-amount {
		display: inline-flex;
		align-items: baseline;
		gap: 4px;
		font-variant-numeric: tabular-nums;
		white-space: nowrap;
	}
	.nutrient-value { font-weight: 700; }
	.nutrient-target,
	.nutrient-unit,
	.nutrient-approx {
		font-size: 0.82rem;
		color: var(--color-text-secondary);
	}
	.nutrient-approx { font-style: italic; }
	.budget-untargeted {
		color: var(--color-text-secondary);
		background: color-mix(in srgb, var(--color-text-secondary) 12%, transparent);
	}
	@media (max-width: 480px) {
		.nutrient-row {
			grid-template-columns: 1fr auto;
		}
		.nutrient-row .budget-chip {
			grid-column: 2;
			justify-self: end;
		}
	}

	.save-meal-form { display: flex; flex-direction: column; gap: var(--space-lg); }
	.save-meal-actions { display: flex; justify-content: flex-end; gap: var(--space-sm); }

	/* Meals — one card with per-slot subsections so the day reads as a
	   single block rather than four floating fragments. */
	.meal-groups {
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
	}
	.meal-head {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
		padding-bottom: var(--space-2xs);
		border-bottom: 1px solid var(--color-border);
	}
	.meal-head h3 {
		margin: 0;
		font-size: 0.95rem;
		font-weight: 700;
	}
	.meal-head-link {
		flex: 1;
		min-width: 0;
		display: flex;
		align-items: center;
		justify-content: space-between;
		flex-wrap: wrap;
		gap: 0 var(--space-md);
		text-decoration: none;
		color: inherit;
		cursor: pointer;
	}
	.meal-head-link:hover h3 {
		color: var(--color-primary-text);
	}
	.meal-kcal {
		color: var(--color-text-secondary);
		font-size: 0.85rem;
		font-variant-numeric: tabular-nums;
		display: inline-flex;
		align-items: center;
		gap: 0.1rem;
		white-space: nowrap;
	}
	.meal-chevron {
		font-size: 1.1rem;
	}
	.meal-add {
		background: var(--color-primary-light);
		color: var(--color-primary-text);
	}
	.meal-add:hover {
		background: color-mix(in srgb, var(--color-primary) 24%, transparent);
		color: var(--color-primary-text);
	}
	.usual-foods {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
		margin-top: var(--space-sm);
	}
	.usual-food {
		display: inline-flex;
		align-items: center;
		gap: var(--space-2xs);
		max-width: 100%;
		min-height: 2.5rem;
	}
	.usual-food .material-symbols { font-size: 1.1rem; }
	.usual-food-added,
	.usual-food-added:hover {
		background: none;
		border-color: var(--color-border);
		color: var(--color-text-secondary);
		cursor: default;
	}
	.usual-text {
		display: flex;
		flex-direction: column;
		min-width: 0;
		text-align: start;
		white-space: normal;
	}
	.usual-name { overflow-wrap: anywhere; }
	.usual-facts {
		font-size: 0.75rem;
		font-weight: 500;
		color: var(--color-text-secondary);
	}
	.meal-list {
		list-style: none;
		margin: var(--space-sm) 0 0;
		padding: 0;
		display: flex;
		flex-direction: column;
	}
	.meal-list li {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-sm) 0;
		border-bottom: 1px solid var(--color-bg-secondary);
	}
	.meal-list li:last-child { border-bottom: none; }
	.item-edit {
		flex: 1;
		min-width: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-2xs);
		padding: var(--space-xs) var(--space-sm);
		margin-inline-start: calc(-1 * var(--space-sm));
		border: none;
		border-radius: var(--radius-sm);
		background: none;
		color: inherit;
		font: inherit;
		text-align: start;
		cursor: pointer;
	}
	.item-edit:hover { background: var(--color-bg-secondary); }
	.item-facts {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-md);
	}
	.item-name { font-size: 0.95rem; color: var(--color-text); overflow-wrap: anywhere; }
	.estimate-badge {
		display: inline-block;
		font-size: var(--font-size-section-label);
		font-weight: 600;
		padding: 1px var(--space-sm);
		border-radius: var(--radius-sm);
		color: var(--color-text-secondary);
		border: 1px dashed var(--color-border);
		white-space: nowrap;
	}
	.item-macros { display: flex; flex-wrap: wrap; gap: var(--space-xs); }
	.macro-chip {
		font-size: var(--font-size-section-label);
		font-weight: 600;
		padding: 1px var(--space-sm);
		border-radius: var(--radius-sm);
		font-variant-numeric: tabular-nums;
		white-space: nowrap;
	}
	.macro-p { color: var(--color-accent-cyan-text); background: color-mix(in srgb, var(--color-accent-cyan) 16%, transparent); }
	.macro-c { color: var(--color-secondary-text); background: color-mix(in srgb, var(--color-secondary) 16%, transparent); }
	.macro-f { color: color-mix(in srgb, var(--color-warning) 45%, var(--color-text)); background: color-mix(in srgb, var(--color-warning) 18%, transparent); }
	.item-kcal-wrap {
		display: inline-flex;
		align-items: baseline;
		gap: var(--space-2xs);
		white-space: nowrap;
	}
	.item-kcal {
		font-variant-numeric: tabular-nums;
		font-weight: 600;
		color: var(--color-text);
	}
	.item-kcal-unit { font-weight: 500; font-size: 0.8rem; color: var(--color-text-tertiary); }
	.load-error-banner {
		display: flex;
		align-items: center;
		gap: var(--space-md);
		padding: var(--space-md) var(--space-lg);
		background: rgba(239, 68, 68, 0.08);
		border: 1px solid rgba(239, 68, 68, 0.3);
		border-radius: var(--radius-md);
		color: var(--color-text);
	}
	.load-error-banner > div {
		flex: 1;
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
	}
	.load-error-detail {
		font-size: 0.78rem;
		color: var(--color-text-tertiary);
	}
	.load-error-banner .material-symbols {
		color: var(--color-danger-text);
		font-size: 1.4rem;
	}

	/* 7-day trend — value labels + a dashed average reference line, today
	   highlighted in the primary colour. The bar track is its own box so
	   the avg line positions against the bar area, not the day labels. */
	/* Metric switch — a compact segmented control so the same chart can plot
	   calories or protein without a second card. */
	.trend-toggle {
		display: inline-flex;
		gap: 2px;
		padding: 2px;
		margin-bottom: var(--space-md);
		background: color-mix(in srgb, var(--color-text-tertiary) 12%, transparent);
		border-radius: 9999px;
	}
	.trend-toggle-btn {
		appearance: none;
		border: none;
		background: none;
		cursor: pointer;
		padding: 0.25rem 0.85rem;
		border-radius: 9999px;
		font-size: 0.8rem;
		font-weight: 600;
		color: var(--color-text-secondary);
		transition: background var(--transition-fast), color var(--transition-fast);
	}
	.trend-toggle-btn:hover { color: var(--color-text); }
	.trend-toggle-btn.active {
		background: var(--color-surface);
		color: var(--color-primary-text);
		box-shadow: var(--shadow-sm);
	}
	.trend-toggle-btn:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 2px;
	}
	/* Seven day-columns each need room for a 4-digit calorie label, which
	   is more than a 320px screen leaves. The bars and their day labels
	   scroll as ONE block so a column stays over its own label; a shared
	   min-width keeps them in register (WCAG 1.4.10). */
	.trend-bars { display: flex; flex-direction: column; gap: var(--space-xs); max-width: 100%; overflow-x: auto; position: relative; }
	.trend-track,
	.trend-days { min-width: calc(7 * 1.75rem + 6 * var(--space-sm)); }
	.trend-track {
		display: flex;
		align-items: flex-end;
		gap: var(--space-sm);
		height: 9rem;
		position: relative;
	}
	.trend-avg-line {
		position: absolute;
		inset-inline: 0;
		border-top: 1px dashed var(--color-text-tertiary);
		opacity: 0.55;
		pointer-events: none;
	}
	/* The calorie goal — a coloured dashed line distinct from the subtle grey
	   avg line, so "where I am" vs "where I'm aiming" read apart at a glance. Its
	   surface-coloured edge keeps it visible across the viewed day's bar,
	   which is the same primary. */
	.trend-goal-line {
		position: absolute;
		inset-inline: 0;
		border-top: 2px dashed var(--color-primary);
		background: var(--color-surface);
		box-shadow: 0 0 0 2px var(--color-surface);
		pointer-events: none;
	}
	.trend-meta {
		display: flex;
		align-items: baseline;
		gap: var(--space-sm);
		flex-wrap: wrap;
		justify-content: flex-end;
	}
	.week-delta {
		font-size: 0.78rem;
		font-weight: 700;
		padding: 2px 9px;
		border-radius: 9999px;
		font-variant-numeric: tabular-nums;
		white-space: nowrap;
	}
	.week-delta-under {
		color: var(--color-accent-orange-text);
		background: color-mix(in srgb, var(--color-primary) 14%, transparent);
	}
	.week-delta-on {
		color: color-mix(in srgb, var(--color-success) 50%, var(--color-text));
		background: color-mix(in srgb, var(--color-success) 16%, transparent);
	}
	.week-delta-over {
		color: color-mix(in srgb, var(--color-warning) 45%, var(--color-text));
		background: color-mix(in srgb, var(--color-warning) 18%, transparent);
	}
	.week-protein:not(.week-delta-on) {
		color: var(--color-text-secondary);
		background: color-mix(in srgb, var(--color-text) 8%, transparent);
	}
	.trend-col {
		flex: 1;
		display: flex;
		flex-direction: column;
		align-items: center;
		height: 100%;
		justify-content: flex-end;
		gap: var(--space-2xs);
	}
	/* Over the goal line, which would otherwise strike through a figure. */
	.trend-val {
		position: relative;
		background: var(--color-surface);
		font-size: var(--font-size-section-label);
		color: var(--color-text-tertiary);
		font-variant-numeric: tabular-nums;
		min-height: 0.9rem;
	}
	.trend-bar {
		width: 70%;
		min-height: 3px;
		/* A flat tint of the primary so past-day bars read on the card
		   surface in both themes (bg-tertiary == surface in dark, so it
		   would vanish). */
		background: color-mix(in srgb, var(--color-primary) 30%, var(--color-surface));
		border-radius: var(--radius-sm) var(--radius-sm) 0 0;
		transition: height 0.4s ease;
	}
	.trend-viewed .trend-bar { background: var(--color-primary); }
	.trend-viewed .trend-val { color: var(--color-primary-text); font-weight: 700; }
	.trend-days { display: flex; gap: var(--space-sm); }
	.trend-day {
		flex: 1;
		text-align: center;
		font-size: var(--font-size-section-label);
		color: var(--color-text-secondary);
	}
	.trend-viewed-day { color: var(--color-text); font-weight: 700; }

	/* Loading skeleton — matches card heights so data arrival doesn't jump. */
	.skeleton-stack { display: flex; flex-direction: column; gap: var(--space-lg); }

	@media (max-width: 36rem) {
		.rings { grid-template-columns: repeat(2, minmax(0, 1fr)); align-items: start; }
		.ring-hero { grid-column: 1 / -1; }
		.water-pips { order: -1; flex-basis: 100%; }
		/* Beside the sidebar's rail a row is narrower than its buttons and its
		   text together: the buttons drop below the text rather than over it. */
		.meal-head,
		.template-row { flex-wrap: wrap; justify-content: flex-end; }
		.meal-head-link { flex-basis: 6.5rem; }
		.template-main { flex-basis: 8rem; }
		.meal-list li { gap: var(--space-xs); }
		.item-facts { flex-wrap: wrap; gap: var(--space-2xs) var(--space-md); }
	}

	@media (max-width: 17rem) {
		.day-label {
			min-width: 0;
		}
		.exercise-unknown > span:not(.material-symbols) {
			flex-basis: 100%;
			min-width: 0;
		}
		.nutrient-row {
			grid-template-columns: minmax(0, 1fr);
		}
		.nutrient-row .budget-chip {
			grid-column: 1;
			justify-self: start;
		}
		.template-name {
			white-space: normal;
		}
	}
</style>
