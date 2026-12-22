<script lang="ts">
	import { untrack } from 'svelte';
	import { updateFoodEntry, type FoodEntry } from '#lib/core/data.ts';
	import {
		AMOUNT_BOUNDS,
		foodEntryPatch,
		isValidAmount,
		scaleNutrients,
	} from '#lib/nutrition/food_entry_edit.ts';
	import { MEAL_SLOTS, type MealSlot } from '#lib/nutrition/nutrition_totals.ts';
	import { trackDirty } from '#lib/core/form_dirty.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import UnsavedChangesGuard from './UnsavedChangesGuard.svelte';

	interface Props {
		entry: FoodEntry;
		onsaved: () => void;
		oncancel: () => void;
	}
	let { entry, onsaved, oncancel }: Props = $props();
	const uid = $props.id();

	/// `food_log.item_name`'s own CHECK.
	const NAME_MAX = 200;

	const initial = untrack(() => entry);
	let name = $state(initial.item_name);
	let slot = $state<MealSlot>(initial.meal_slot ?? 'snack');
	let amount = $state<number | null>(1);
	let saving = $state(false);

	const dirty = trackDirty(() => ({ name, slot, amount }));
	const scaled = $derived(scaleNutrients(initial, isValidAmount(amount) ? amount : 1));

	async function save() {
		if (saving || !name.trim() || !isValidAmount(amount)) return;
		saving = true;
		try {
			const patch = foodEntryPatch(initial, { name, slot, amount });
			if (Object.keys(patch).length > 0) await updateFoodEntry(initial.id, patch);
			dirty.rebaseline();
			onsaved();
		} catch (e) {
			console.warn('food edit not saved', e);
			showToast(m('nutrition.editFailed'), 'error');
			saving = false;
		}
	}
</script>

<UnsavedChangesGuard isDirty={dirty.isDirty} />

<form
	class="editor-form food-entry-editor"
	data-testid="food-entry-editor"
	novalidate
	onsubmit={(e) => {
		e.preventDefault();
		void save();
	}}
>
	<label class="field">
		<span class="section-label">{m('nutrition.itemName')}</span>
		<input type="text" bind:value={name} maxlength={NAME_MAX} data-testid="edit-food-name" />
	</label>
	<label class="field">
		<span class="section-label">{m('nutrition.mealSlot')}</span>
		<select bind:value={slot} data-testid="edit-food-slot">
			{#each MEAL_SLOTS as s (s)}
				<option value={s}>{m(`nutrition.slot_${s}`)}</option>
			{/each}
		</select>
	</label>
	<div class="field">
		<label>
			<span class="section-label">{m('nutrition.editAmount')}</span>
			<input
				type="number"
				inputmode="decimal"
				min={AMOUNT_BOUNDS.min}
				max={AMOUNT_BOUNDS.max}
				step="any"
				bind:value={amount}
				aria-invalid={!isValidAmount(amount)}
				aria-describedby="{uid}-amount-hint"
				data-testid="edit-food-amount"
			/>
		</label>
		<span class="field-hint" id="{uid}-amount-hint">{m('nutrition.editAmountHint')}</span>
	</div>
	<dl class="preview" aria-live="polite" data-testid="edit-food-preview">
		<div><dt>{m('nutrition.calories')}</dt><dd>{scaled.calories ?? 0} kcal</dd></div>
		{#if scaled.protein_g !== null}<div><dt>{m('nutrition.protein')}</dt><dd>{scaled.protein_g} g</dd></div>{/if}
		{#if scaled.carbs_g !== null}<div><dt>{m('nutrition.carbs')}</dt><dd>{scaled.carbs_g} g</dd></div>{/if}
		{#if scaled.fat_g !== null}<div><dt>{m('nutrition.fat')}</dt><dd>{scaled.fat_g} g</dd></div>{/if}
	</dl>
	<div class="actions">
		<button class="btn btn-outline" type="button" onclick={oncancel}>{m('nutrition.cancel')}</button>
		<button
			class="btn btn-primary"
			type="submit"
			disabled={saving || !name.trim() || !isValidAmount(amount)}
			data-testid="edit-food-save"
		>{m('nutrition.editSave')}</button>
	</div>
</form>

<style>
	.food-entry-editor {
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
	}
	.preview {
		display: grid;
		grid-template-columns: repeat(auto-fit, minmax(min(6rem, 100%), 1fr));
		gap: var(--space-sm) var(--space-md);
		margin: 0;
		padding: var(--space-md);
		background: var(--color-bg-secondary);
		border-radius: var(--radius-md);
	}
	.preview dt {
		font-size: 0.8rem;
		color: var(--color-text-secondary);
	}
	.preview dd {
		margin: 0;
		font-weight: 600;
		color: var(--color-text);
		font-variant-numeric: tabular-nums;
	}
	.actions {
		display: flex;
		justify-content: flex-end;
		gap: var(--space-sm);
	}
</style>
