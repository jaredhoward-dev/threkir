<script lang="ts">
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { onMount, tick, untrack } from 'svelte';
	import { SvelteSet } from 'svelte/reactivity';
	import AppSearchField from './AppSearchField.svelte';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import { searchFoodSources, scalePortion, type FoodSearchResult } from '#lib/nutrition/food_search.ts';
	import { diaryWindow, entryTimestampFor, isoDateOf } from '#lib/nutrition/diary_day.ts';
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import { foodKey, recentFoods } from '#lib/nutrition/food_memory.ts';
	import { repeatEntry } from '#lib/nutrition/food_entry_edit.ts';
	import { createFoodEntry, fetchFoodHistory, type FoodEntry } from '#lib/core/data.ts';
	import { MEAL_SLOTS, type MealSlot } from '#lib/nutrition/nutrition_totals.ts';
	import { m, currentLocale } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { PUBLIC_USDA_FDC_API_KEY } from '$app/env/public';
	import { trackDirty } from '#lib/core/form_dirty.ts';
	import ConfirmDialog from './ConfirmDialog.svelte';
	import UnsavedChangesGuard from './UnsavedChangesGuard.svelte';
	import { noteModalityData } from '#lib/stores/modality_visibility.svelte.ts';

	// Fail-closed USDA gate: with PUBLIC_USDA_FDC_API_KEY unset the USDA source
	// is simply not queried — Open Food Facts still works, no error, no broken
	// UI. Declared optional in src/env.ts so an unconfigured build doesn't fail.
	const usdaApiKey = PUBLIC_USDA_FDC_API_KEY ?? '';

	interface Props {
		oncreated: () => void;
		/// Local `YYYY-MM-DD` the entry belongs to. Omitted (the default) logs at
		/// the current instant; a host showing an earlier diary day passes that
		/// day so the entry lands on it instead of on today.
		diaryDate?: string;
		/// The meal the composer opens on; breakfast when the host names none.
		initialSlot?: MealSlot;
		/// A recent food was logged and the composer stays open for the next.
		onadded?: () => void;
	}
	let { oncreated, diaryDate, initialSlot, onadded }: Props = $props();

	/// Resolved at save time, not at open time: a composer left open across
	/// midnight would otherwise stamp the entry onto the day it was opened,
	/// where the host's own view can no longer show it.
	function startedAt(): string | undefined {
		return diaryDate ? entryTimestampFor(diaryDate, new Date()) : undefined;
	}

	let query = $state('');
	let searching = $state(false);
	let results = $state<FoodSearchResult[]>([]);
	let searched = $state(false);
	let searchFailed = $state(false);

	// The picked result is confirmed in a portion step before logging. That
	// step replaces the search view in place (rather than a nested modal) so
	// the editor renders identically whether the host is a modal or a page.
	let picked = $state<FoodSearchResult | null>(null);
	let portionG = $state<number>(100);
	let mealSlot = $state<MealSlot>(untrack(() => initialSlot) ?? 'breakfast');
	let saving = $state(false);

	// Manual fallback (no DB match). The macro fields bind to <input
	// type="number">, so Svelte stores a number (or null when empty) — never
	// call string methods on them.
	let manualOpen = $state(false);
	let manualName = $state('');
	let manualKcal = $state<number | null>(null);
	let manualProtein = $state<number | null>(null);
	let manualCarbs = $state<number | null>(null);
	let manualFat = $state<number | null>(null);
	let manualFiber = $state<number | null>(null);
	let manualSugar = $state<number | null>(null);
	let manualSodium = $state<number | null>(null);
	let manualSatFat = $state<number | null>(null);
	let manualCholesterol = $state<number | null>(null);

	// The search query and the meal-slot pick are deliberately outside the
	// snapshot: both are one tap to recreate, and arming a leave prompt on a
	// half-typed search would fire on every visit (decisions.md § 478).
	const dirty = trackDirty(() => ({
		picked: picked?.code ?? null,
		portionG,
		manualName,
		manualKcal,
		manualProtein,
		manualCarbs,
		manualFat,
		manualFiber,
		manualSugar,
		manualSodium,
		manualSatFat,
		manualCholesterol,
	}));

	let searchTimer: ReturnType<typeof setTimeout> | null = null;
	function onQueryInput() {
		if (searchTimer) clearTimeout(searchTimer);
		searchTimer = setTimeout(() => void runSearch(), 350);
	}

	async function runSearch() {
		const q = query.trim();
		if (!q) {
			results = [];
			searched = false;
			searchFailed = false;
			return;
		}
		searching = true;
		searchFailed = false;
		try {
			results = await searchFoodSources(q, { usdaApiKey, lang: currentLocale() });
		} catch {
			// Distinguish a failed search from a genuinely empty one so the
			// user sees a retry affordance, not a misleading "no matches".
			results = [];
			searchFailed = true;
		} finally {
			searching = false;
			searched = true;
		}
	}

	let searchInput = $state<HTMLInputElement | null>(null);
	let portionInput = $state<HTMLInputElement | null>(null);

	const resultId = (r: FoodSearchResult) => `food-result-${r.source}-${r.code}`;

	const searchStatus = $derived.by(() => {
		if (picked || !query.trim()) return '';
		if (searching) return m('nutrition.searching');
		if (searchFailed) return m('nutrition.searchFailed');
		if (!searched) return '';
		return results.length > 0
			? m('nutrition.searchFound', { n: results.length })
			: m('nutrition.noResults');
	});

	async function pick(r: FoodSearchResult) {
		picked = r;
		portionG = 100;
		await tick();
		portionInput?.focus();
	}

	async function unpick() {
		const from = picked;
		picked = null;
		await tick();
		const row = from && document.getElementById(resultId(from));
		(row || searchInput)?.focus();
	}

	const portionMacros = $derived(
		picked ? scalePortion(picked.per100g, portionG || 0) : null,
	);

	async function confirmLog() {
		if (saving || !picked || !portionMacros) return;
		saving = true;
		try {
			await createFoodEntry({
				item_name: picked.name,
				meal_slot: mealSlot,
				calories: portionMacros.calories,
				protein_g: portionMacros.proteinG,
				carbs_g: portionMacros.carbsG,
				fat_g: portionMacros.fatG,
				fiber_g: portionMacros.fiberG,
				sugar_g: portionMacros.sugarG,
				sodium_mg: portionMacros.sodiumMg,
				saturated_fat_g: portionMacros.saturatedFatG,
				cholesterol_mg: portionMacros.cholesterolMg,
				product_ref: `${picked.source}:${picked.code}`,
				started_at: startedAt(),
			});
			noteModalityData('nutrition');
			showToast(m('nutrition.added'), 'success');
			dirty.rebaseline();
			oncreated();
		} catch (e) {
			showToast(m('nutrition.addFailed', { error: errorCopy(e, m, 'nutrition.addFailed') }), 'error');
			saving = false;
		}
	}

	const HISTORY_DAYS = 28;
	let history = $state<FoodEntry[]>([]);
	const recent = $derived(recentFoods(history, { slot: mealSlot }));
	const addingRecent = new SvelteSet<string>();
	/// What runs once the reader agrees to drop what they typed.
	let leaving = $state.raw<(() => void) | null>(null);
	let addedCount = $state(0);

	// A shortcut beside the search, so a failed read leaves it out.
	onMount(() => {
		const since = diaryWindow(isoDateOf(new Date()), HISTORY_DAYS);
		if (!since) return;
		fetchFoodHistory(since.startIso).then(
			(rows) => (history = rows),
			(e) => console.warn('recent foods not read', e),
		);
	});

	async function addRecent(entry: FoodEntry) {
		const key = foodKey(entry.item_name);
		if (addingRecent.has(key)) return;
		addingRecent.add(key);
		try {
			await createFoodEntry({ ...repeatEntry(entry, mealSlot), started_at: startedAt() });
			noteModalityData('nutrition');
			addedCount++;
			showToast(m('nutrition.foodAdded', { item: entry.item_name }), 'success');
			onadded?.();
		} catch (e) {
			showToast(m('nutrition.addFailed', { error: errorCopy(e, m, 'nutrition.addFailed') }), 'error');
		} finally {
			addingRecent.delete(key);
		}
	}

	/// Every way out that is not a save: Done, and the host dialog's own close
	/// button, Escape and backdrop.
	export function requestClose(close: () => void): void {
		if (leaving) return;
		if (saving) showToast(m('common.unsavedBusy'), 'info');
		else if (dirty.isDirty()) leaving = close;
		else close();
	}

	function discardAndLeave() {
		const close = leaving;
		dirty.rebaseline();
		leaving = null;
		close?.();
	}

	async function saveManual() {
		const name = manualName.trim();
		if (saving || !name) return;
		saving = true;
		try {
			await createFoodEntry({
				item_name: name,
				meal_slot: mealSlot,
				calories: manualKcal,
				protein_g: manualProtein,
				carbs_g: manualCarbs,
				fat_g: manualFat,
				fiber_g: manualFiber,
				sugar_g: manualSugar,
				sodium_mg: manualSodium,
				saturated_fat_g: manualSatFat,
				cholesterol_mg: manualCholesterol,
				started_at: startedAt(),
			});
			noteModalityData('nutrition');
			showToast(m('nutrition.added'), 'success');
			dirty.rebaseline();
			oncreated();
		} catch (e) {
			showToast(m('nutrition.addFailed', { error: errorCopy(e, m, 'nutrition.addFailed') }), 'error');
			saving = false;
		}
	}
</script>

<UnsavedChangesGuard isDirty={dirty.isDirty} />

<ConfirmDialog
	open={leaving !== null}
	data-testid="log-food-discard"
	title={m('common.unsavedTitle')}
	message={m('common.unsavedBody')}
	confirmLabel={m('common.discard')}
	danger
	onconfirm={discardAndLeave}
	oncancel={() => (leaving = null)}
/>

<div class="food-log-editor">
	<p class="visually-hidden" role="status" data-testid="food-search-status">{searchStatus}</p>
	{#if picked}
		<div class="portion" data-testid="portion-dialog">
			<div class="portion-head">
				<button type="button" class="back-link" onclick={() => void unpick()}>
					<span class="material-symbols" aria-hidden="true">arrow_back</span>
					{m('nutrition.back')}
				</button>
				<span class="portion-name" id="food-portion-name">{picked.name}</span>
			</div>
			<div class="field">
				<label><span class="section-label">{m('nutrition.portionGrams')}</span>
					<input
						type="number"
						min="1"
						inputmode="numeric"
						bind:value={portionG}
						bind:this={portionInput}
						data-testid="portion-grams"
						aria-describedby="food-portion-name food-portion-hint"
					/></label>
				<span class="field-hint" id="food-portion-hint">{m('nutrition.portionGramsHint')}</span>
			</div>
			{#if portionMacros}
				<div class="portion-macros">
					<div class="portion-cal">
						<span class="portion-cal-val">{portionMacros.calories}</span>
						<span class="portion-cal-unit">kcal</span>
					</div>
					<dl class="portion-grid">
						<div><dt>{m('nutrition.protein')}</dt><dd>{portionMacros.proteinG} g</dd></div>
						<div><dt>{m('nutrition.carbs')}</dt><dd>{portionMacros.carbsG} g</dd></div>
						<div><dt>{m('nutrition.fat')}</dt><dd>{portionMacros.fatG} g</dd></div>
					</dl>
				</div>
				{#if portionMacros.fiberG != null || portionMacros.sugarG != null || portionMacros.sodiumMg != null || portionMacros.saturatedFatG != null || portionMacros.cholesterolMg != null}
					<dl class="portion-extended" data-testid="portion-extended">
						{#if portionMacros.fiberG != null}<div><dt>{m('nutrition.fiber')}</dt><dd>{portionMacros.fiberG} g</dd></div>{/if}
						{#if portionMacros.sugarG != null}<div><dt>{m('nutrition.sugar')}</dt><dd>{portionMacros.sugarG} g</dd></div>{/if}
						{#if portionMacros.saturatedFatG != null}<div><dt>{m('nutrition.saturatedFat')}</dt><dd>{portionMacros.saturatedFatG} g</dd></div>{/if}
						{#if portionMacros.sodiumMg != null}<div><dt>{m('nutrition.sodium')}</dt><dd>{portionMacros.sodiumMg} mg</dd></div>{/if}
						{#if portionMacros.cholesterolMg != null}<div><dt>{m('nutrition.cholesterol')}</dt><dd>{portionMacros.cholesterolMg} mg</dd></div>{/if}
					</dl>
				{/if}
			{/if}
			<div class="portion-actions">
				<button class="btn btn-outline" type="button" onclick={() => void unpick()}>{m('nutrition.cancel')}</button>
				<button class="btn btn-primary" type="button" aria-disabled={saving} onclick={confirmLog} data-testid="confirm-log">
					{m('nutrition.add')}
				</button>
			</div>
		</div>
	{:else}
		<div class="search-card">
			<div class="search-field">
				<AppSearchField
					bind:value={query}
					bind:input={searchInput}
					oninput={onQueryInput}
					label={m('nutrition.searchPlaceholder')}
					testid="food-search"
					describedby="food-search-hint"
				/>
			</div>
			<span class="field-hint" id="food-search-hint">{m('nutrition.searchHint')}</span>
			<div class="slot-select">
				<label>
					<span class="section-label">{m('nutrition.mealSlot')}</span>
					<select
						class="toolbar-select"
						bind:value={mealSlot}
						data-testid="meal-slot"
						aria-describedby="food-slot-hint"
					>
						{#each MEAL_SLOTS as s (s)}
							<option value={s}>{m(`nutrition.slot_${s}`)}</option>
						{/each}
					</select>
				</label>
				<span class="field-hint" id="food-slot-hint">{m('nutrition.mealSlotHint')}</span>
			</div>
		</div>

		{#if !query.trim()}
			{#if recent.length > 0}
				<div class="recent">
					<SectionHeader level={3} flush id="recent-foods-heading" label={m('nutrition.recentHeading')} />
					<ul class="results" aria-labelledby="recent-foods-heading" data-testid="recent-foods">
						{#each recent as r (r.id)}
							<li>
								<button
									type="button"
									class="result"
									aria-label={m('nutrition.addUsual', { item: r.item_name, meal: m(`nutrition.slot_${mealSlot}`) })}
									aria-describedby={r.calories === null ? undefined : `recent-kcal-${r.id}`}
									aria-busy={addingRecent.has(foodKey(r.item_name))}
									onclick={() => void addRecent(r)}
								>
									<span class="result-main"><span class="result-name">{r.item_name}</span></span>
									{#if r.calories !== null}
										<span class="result-kcal" id={`recent-kcal-${r.id}`}>{Math.round(r.calories)}<span class="result-kcal-unit"> kcal</span></span>
									{/if}
									<span class="material-symbols recent-add" aria-hidden="true">add</span>
								</button>
							</li>
						{/each}
					</ul>
				</div>
			{/if}
		{:else if searching}
			<div class="results-state" data-testid="searching">
				{#each Array(4) as _, i (i)}
					<SkeletonBlock height="3.5rem" radius="var(--radius-md)" />
				{/each}
			</div>
		{:else if results.length > 0}
			<ul class="results" data-testid="food-results">
				{#each results as r (r.code)}
					<li>
						<button type="button" id={resultId(r)} class="result" onclick={() => void pick(r)}>
							<span class="result-main">
								<span class="result-name">{r.name}</span>
								<span class="result-meta">
									{#if r.brand}<span class="brand">{r.brand}</span>{/if}
									<span class="source-tag source-{r.source}">{m(`nutrition.source_${r.source}`)}</span>
								</span>
							</span>
							<span class="result-kcal">{Math.round(r.per100g.calories)}<span class="result-kcal-unit"> kcal / 100 g</span></span>
							<span class="material-symbols result-chevron" aria-hidden="true">chevron_right</span>
						</button>
					</li>
				{/each}
			</ul>
		{:else if searchFailed}
			<div class="results-state empty" data-testid="search-failed">
				<span class="material-symbols empty-icon" aria-hidden="true">cloud_off</span>
				<p class="muted">{m('nutrition.searchFailed')}</p>
				<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(runSearch, ['[data-testid="search-failed"] button', '[data-testid="food-results"]', '[data-testid="food-search"]'])}>
					{m('nutrition.searchRetry')}
				</button>
			</div>
		{:else if searched}
			<div class="results-state empty" data-testid="no-results">
				<span class="material-symbols empty-icon" aria-hidden="true">search_off</span>
				<p class="muted">{m('nutrition.noResults')}</p>
			</div>
		{/if}

		<div class="manual-section">
			<button class="btn btn-outline manual-toggle" type="button" aria-expanded={manualOpen} onclick={() => (manualOpen = !manualOpen)}>
				<span class="material-symbols" aria-hidden="true">edit_note</span>
				{m('nutrition.manualEntry')}
			</button>

			{#if manualOpen}
				<section class="manual" data-testid="manual-entry">
					<div class="field">
						<label><span class="section-label">{m('nutrition.itemName')}</span>
							<input
								type="text"
								bind:value={manualName}
								data-testid="manual-name"
								aria-describedby="food-manual-name-hint"
							/></label>
						<span class="field-hint" id="food-manual-name-hint">{m('nutrition.itemNameHint')}</span>
					</div>
					<div class="macro-grid">
						<label class="field"><span class="section-label">{m('nutrition.calories')}</span>
							<input
								type="number"
								min="0"
								inputmode="numeric"
								bind:value={manualKcal}
								aria-describedby="food-macro-hint"
							/></label>
						<label class="field"><span class="section-label">{m('nutrition.protein')} (g)</span>
							<input
								type="number"
								min="0"
								inputmode="numeric"
								bind:value={manualProtein}
								aria-describedby="food-macro-hint"
							/></label>
						<label class="field"><span class="section-label">{m('nutrition.carbs')} (g)</span>
							<input
								type="number"
								min="0"
								inputmode="numeric"
								bind:value={manualCarbs}
								aria-describedby="food-macro-hint"
							/></label>
						<label class="field"><span class="section-label">{m('nutrition.fat')} (g)</span>
							<input
								type="number"
								min="0"
								inputmode="numeric"
								bind:value={manualFat}
								aria-describedby="food-macro-hint"
							/></label>
						<label class="field"><span class="section-label">{m('nutrition.fiber')} (g)</span>
							<input
								type="number"
								min="0"
								inputmode="numeric"
								bind:value={manualFiber}
								aria-describedby="food-macro-hint"
							/></label>
						<label class="field"><span class="section-label">{m('nutrition.sugar')} (g)</span>
							<input
								type="number"
								min="0"
								inputmode="numeric"
								bind:value={manualSugar}
								aria-describedby="food-macro-hint"
							/></label>
						<label class="field"><span class="section-label">{m('nutrition.saturatedFat')} (g)</span>
							<input
								type="number"
								min="0"
								inputmode="numeric"
								bind:value={manualSatFat}
								aria-describedby="food-macro-hint"
							/></label>
						<label class="field"><span class="section-label">{m('nutrition.sodium')} (mg)</span>
							<input
								type="number"
								min="0"
								inputmode="numeric"
								bind:value={manualSodium}
								aria-describedby="food-macro-hint"
							/></label>
						<label class="field"><span class="section-label">{m('nutrition.cholesterol')} (mg)</span>
							<input
								type="number"
								min="0"
								inputmode="numeric"
								bind:value={manualCholesterol}
								aria-describedby="food-macro-hint"
							/></label>
					</div>
					<span class="field-hint" id="food-macro-hint">{m('nutrition.macroHint')}</span>
					<button class="btn btn-primary manual-save" type="button" disabled={!manualName.trim()} aria-disabled={saving} onclick={saveManual}>
						{m('nutrition.add')}
					</button>
				</section>
			{/if}
		</div>

		{#if addedCount > 0}
			<div class="added-bar">
				<span data-testid="added-count">{m('nutrition.addedCount', { n: addedCount })}</span>
				<button class="btn btn-primary" type="button" onclick={() => requestClose(oncreated)} data-testid="add-done">{m('nutrition.addDone')}</button>
			</div>
		{/if}
	{/if}
</div>

<style>
	.food-log-editor {
		position: relative;
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
	}
	.muted { color: var(--color-text-secondary); }

	.search-card {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
	}
	.search-field {
		position: relative;
		display: flex;
		align-items: center;
	}
	.slot-select {
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
		max-width: 16rem;
	}
	.slot-select .toolbar-select { font-size: 0.95rem; padding: var(--space-sm) calc(var(--space-md) + var(--space-lg)) var(--space-sm) var(--space-md); }

	.results { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: var(--space-xs); }
	.result {
		width: 100%;
		text-align: start;
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		padding: var(--space-md);
		cursor: pointer;
		display: flex;
		align-items: center;
		gap: var(--space-md);
		transition: border-color var(--transition-fast), box-shadow var(--transition-fast);
	}
	.result:hover {
		border-color: var(--color-primary);
		box-shadow: var(--shadow-sm);
	}
	.result-main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: var(--space-2xs); }
	.result-name { font-size: 0.95rem; color: var(--color-text); overflow-wrap: anywhere; }
	.result-meta { display: flex; flex-wrap: wrap; align-items: center; gap: var(--space-2xs) var(--space-xs); }
	.brand { color: var(--color-text-secondary); font-size: 0.8rem; overflow-wrap: anywhere; }
	.source-tag {
		flex-shrink: 0;
		font-size: var(--font-size-section-label);
		font-weight: 600;
		text-transform: uppercase;
		letter-spacing: 0.03em;
		padding: 1px 6px;
		border-radius: var(--radius-sm);
		background: var(--color-bg-tertiary);
		color: var(--color-text-tertiary);
	}
	.source-usda { background: var(--color-primary-light); color: var(--color-accent-orange-text); }
	.result-kcal {
		font-size: 0.95rem;
		font-weight: 600;
		color: var(--color-text);
		white-space: nowrap;
		font-variant-numeric: tabular-nums;
	}
	.result-kcal-unit { font-size: 0.75rem; font-weight: 500; color: var(--color-text-tertiary); margin-inline-start: 3px; }
	.result-chevron { color: var(--color-text-tertiary); flex-shrink: 0; }

	.recent {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	.recent .result {
		min-height: var(--tap-target-min);
		padding-block: var(--space-sm);
	}
	.recent-add { color: var(--color-primary); flex-shrink: 0; }
	@media (max-width: 30rem) {
		.result {
			display: grid;
			grid-template-columns: minmax(0, 1fr) auto;
			gap: var(--space-2xs) var(--space-md);
		}
		.result-kcal { grid-row: 2; }
		.result > .material-symbols {
			grid-column: 2;
			grid-row: 1 / span 2;
		}
	}
	.added-bar {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-sm) var(--space-md);
		padding-top: var(--space-md);
		border-top: 1px solid var(--color-border);
		color: var(--color-text-secondary);
	}

	.results-state {
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
	}
	.results-state.empty {
		align-items: center;
		text-align: center;
		gap: var(--space-sm);
		padding: var(--space-xl) var(--space-lg);
		background: var(--color-surface);
		border: 1px dashed var(--color-border);
		border-radius: var(--radius-lg);
	}
	.results-state.empty p { margin: 0; }
	.empty-icon { font-size: 2.25rem; color: var(--color-text-tertiary); opacity: 0.7; }

	.manual-section { display: flex; flex-direction: column; gap: var(--space-md); }
	.manual-toggle {
		align-self: flex-start;
		display: inline-flex;
		align-items: center;
		gap: var(--space-xs);
	}
	.manual-toggle .material-symbols { font-size: 1.1rem; }
	.manual { display: flex; flex-direction: column; gap: var(--space-md); }
	.macro-grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: var(--space-md); }
	.field { display: flex; flex-direction: column; gap: var(--space-xs); }
	/* This editor is not an .editor-form, so the label-as-column and the
	   explanation line under a control are set here rather than inherited. */
	.field label,
	.slot-select label {
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
	}
	.field-hint {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
	.field input {
		width: 100%;
		padding: var(--space-sm) var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-bg-secondary);
		color: var(--color-text);
		font-size: 0.95rem;
	}
	.field input:focus-visible {
		outline: none;
		border-color: var(--color-primary);
		box-shadow: 0 0 0 3px var(--color-primary-light);
		background: var(--color-surface);
	}
	.manual-save { align-self: flex-start; }

	.portion { display: flex; flex-direction: column; gap: var(--space-lg); }
	.portion-head {
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
	}
	.back-link {
		display: inline-flex;
		align-items: center;
		gap: var(--space-2xs);
		align-self: flex-start;
		background: none;
		border: none;
		padding: 0;
		cursor: pointer;
		color: var(--color-text-secondary);
		font-size: 0.9rem;
		font-weight: 500;
	}
	.back-link:hover { color: var(--color-primary-text); }
	.back-link .material-symbols { font-size: 1.05rem; }
	.portion-name { font-size: 1.1rem; font-weight: 600; color: var(--color-text); }
	.portion-macros {
		display: flex;
		align-items: center;
		gap: var(--space-lg);
		padding: var(--space-md);
		background: var(--color-bg-secondary);
		border-radius: var(--radius-md);
	}
	.portion-cal { display: flex; flex-direction: column; align-items: center; line-height: 1.1; flex-shrink: 0; }
	.portion-cal-val { font-size: 1.6rem; font-weight: 700; color: var(--color-text); font-variant-numeric: tabular-nums; }
	.portion-cal-unit { font-size: 0.75rem; color: var(--color-text-tertiary); text-transform: uppercase; letter-spacing: var(--section-label-tracking); }
	.portion-grid {
		flex: 1;
		display: grid;
		grid-template-columns: repeat(3, minmax(0, 1fr));
		gap: var(--space-md);
		margin: 0;
	}
	.portion-grid div { display: flex; flex-direction: column; gap: var(--space-2xs); }
	.portion-grid dt {
		font-size: var(--font-size-section-label);
		font-weight: 600;
		text-transform: uppercase;
		letter-spacing: var(--section-label-tracking);
		color: var(--color-text-tertiary);
	}
	.portion-grid dd {
		margin: 0;
		font-weight: 600;
		color: var(--color-text);
		font-variant-numeric: tabular-nums;
	}
	.portion-extended {
		display: grid;
		grid-template-columns: repeat(auto-fit, minmax(min(7rem, 100%), 1fr));
		gap: var(--space-sm) var(--space-md);
		margin: 0;
		padding: var(--space-md);
		background: var(--color-bg-secondary);
		border-radius: var(--radius-md);
	}
	.portion-extended div { display: flex; justify-content: space-between; gap: var(--space-sm); }
	.portion-extended dt {
		font-size: var(--font-size-section-label);
		font-weight: 600;
		text-transform: uppercase;
		letter-spacing: var(--section-label-tracking);
		color: var(--color-text-tertiary);
	}
	.portion-extended dd { margin: 0; font-weight: 600; color: var(--color-text); font-variant-numeric: tabular-nums; }
	.portion-actions { display: flex; justify-content: flex-end; gap: var(--space-sm); }
</style>
