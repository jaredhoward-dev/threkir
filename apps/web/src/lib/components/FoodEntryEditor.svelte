<script lang="ts">
	import { charLimit, refuseTooLong } from '#lib/util/char_limit.svelte.ts';
	import { untrack } from 'svelte';
	import { updateFoodEntry, type FoodEntry } from '#lib/core/data.ts';
	import {
		AMOUNT_BOUNDS,
		FIGURE_KEYS,
		figureAt,
		figureBase,
		foodEntryPatch,
		isValidAmount,
		isValidFigure,
		nutrientMax,
		type FigureBases,
		type FigureKey,
	} from '#lib/nutrition/food_entry_edit.ts';
	import { MEAL_SLOTS, type MealSlot } from '#lib/nutrition/nutrition_totals.ts';
	import { trackDirty } from '#lib/core/form_dirty.ts';
	import { formatDecimal, formatInteger } from '#lib/format/number.ts';
	import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import ConfirmDialog from './ConfirmDialog.svelte';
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
	const original: FigureBases = {
		calories: initial.calories,
		protein_g: initial.protein_g,
		carbs_g: initial.carbs_g,
		fat_g: initial.fat_g,
	};
	let name = $state(initial.item_name);
	let slot = $state<MealSlot>(initial.meal_slot ?? 'snack');
	let amount = $state<number | null>(1);
	/// The last usable amount, which the figures stay at while the field is not.
	let applied = $state(1);
	let bases = $state<FigureBases>({ ...original });
	let shown = $state<FigureBases>({ ...original });
	// A number input reads as empty for text it cannot parse, which must not
	// be taken for a figure the person cleared.
	let unreadable = $state<Partial<Record<FigureKey, boolean>>>({});
	let saving = $state(false);
	let confirmDiscard = $state(false);

	const dirty = trackDirty(() => ({
		name,
		slot,
		amount,
		shown: { ...shown },
		unreadable: FIGURE_KEYS.filter((k) => unreadable[k]),
	}));

	const labels = $derived<Record<FigureKey, string>>({
		calories: m('nutrition.calories'),
		protein_g: `${m('nutrition.protein')} (g)`,
		carbs_g: `${m('nutrition.carbs')} (g)`,
		fat_g: `${m('nutrition.fat')} (g)`,
	});

	function figureError(key: FigureKey): string | null {
		if (unreadable[key]) return m('nutrition.editEnterNumber');
		if (isValidFigure(key, figureAt(bases[key], applied))) return null;
		return m('nutrition.editOutOfRange', {
			min: '0',
			max: formatInteger(nutrientMax(key), currentLocale()),
		});
	}

	const canSave = $derived(
		!!name.trim() && isValidAmount(amount) && FIGURE_KEYS.every((k) => figureError(k) === null),
	);

	function onAmount() {
		if (!isValidAmount(amount)) return;
		applied = amount;
		for (const key of FIGURE_KEYS) {
			if (bases[key] !== null) shown[key] = figureAt(bases[key], applied);
		}
	}

	function onFigure(key: FigureKey, input: HTMLInputElement) {
		unreadable[key] = input.validity.badInput;
		bases[key] = shown[key] === figureAt(original[key], applied)
			? original[key]
			: figureBase(shown[key], applied);
	}

	/// Every way out of the form that is not a save: Cancel, the dialog's own
	/// close button, Escape and the backdrop.
	export function requestClose(): void {
		if (confirmDiscard) return;
		if (saving) showToast(m('common.unsavedBusy'), 'info');
		else if (dirty.isDirty()) confirmDiscard = true;
		else oncancel();
	}

	async function save() {
		if (refuseTooLong([name, NAME_MAX])) return;
		if (saving || !canSave) return;
		saving = true;
		try {
			const patch = foodEntryPatch(initial, { name, slot, amount: applied, figures: bases });
			if (Object.keys(patch).length > 0) await updateFoodEntry(initial.id, patch);
			dirty.rebaseline();
			saving = false;
			onsaved();
		} catch (e) {
			console.warn('food edit not saved', e);
			showToast(m('nutrition.editFailed'), 'error');
			saving = false;
		}
	}
</script>

<UnsavedChangesGuard isDirty={dirty.isDirty} isBusy={() => saving} />

<ConfirmDialog
	open={confirmDiscard}
	data-testid="edit-food-discard"
	title={m('common.unsavedTitle')}
	message={m('common.unsavedBody')}
	confirmLabel={m('common.discard')}
	danger
	onconfirm={oncancel}
	oncancel={() => (confirmDiscard = false)}
/>

<form
	class="editor-form food-entry-editor"
	data-testid="food-entry-editor"
	novalidate
	onsubmit={(e) => {
		e.preventDefault();
		void save();
	}}
>
	<div class="fields">
		<div class="field">
			<label>
				<span class="section-label">{m('nutrition.itemName')}</span>
				<input
					type="text"
					readonly={saving}
					bind:value={name}
					{@attach charLimit(NAME_MAX, () => name)}
					aria-invalid={!name.trim()}
					aria-describedby="{uid}-name-error"
					data-testid="edit-food-name"
				/>
			</label>
			<span class="field-error" id="{uid}-name-error" role="alert">{name.trim() ? '' : m('nutrition.itemNameRequired')}</span>
		</div>
		<label class="field">
			<span class="section-label">{m('nutrition.mealSlot')}</span>
			<select bind:value={slot} disabled={saving} data-testid="edit-food-slot">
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
					readonly={saving}
					inputmode="decimal"
					min={AMOUNT_BOUNDS.min}
					max={AMOUNT_BOUNDS.max}
					step="any"
					bind:value={amount}
					oninput={onAmount}
					aria-invalid={!isValidAmount(amount)}
					aria-describedby="{uid}-amount-error {uid}-amount-hint"
					data-testid="edit-food-amount"
				/>
			</label>
			<span class="field-error" id="{uid}-amount-error" role="alert" data-testid="edit-food-amount-error">{isValidAmount(amount)
					? ''
					: m('nutrition.editOutOfRange', {
							min: formatDecimal(AMOUNT_BOUNDS.min, 2, currentLocale()),
							max: formatInteger(AMOUNT_BOUNDS.max, currentLocale()),
						})}</span>
			<span class="field-hint" id="{uid}-amount-hint">{m('nutrition.editAmountHint')}</span>
		</div>
		<div class="figures">
			{#each FIGURE_KEYS as key (key)}
				{const error = $derived(figureError(key))}
				<div class="field">
					<label>
						<span class="section-label">{labels[key]}</span>
						<input
							type="number"
							readonly={saving}
							inputmode="decimal"
							min="0"
							max={nutrientMax(key)}
							step="any"
							bind:value={shown[key]}
							oninput={(e) => onFigure(key, e.currentTarget)}
							aria-invalid={error !== null}
							aria-describedby="{uid}-{key}-error"
							data-testid={`edit-food-${key}`}
						/>
					</label>
					<span class="field-error" id="{uid}-{key}-error" role="alert">{error ?? ''}</span>
				</div>
			{/each}
		</div>
	</div>
	<div class="actions">
		<button class="btn btn-outline" type="button" onclick={requestClose}>{m('nutrition.cancel')}</button>
		<button
			class="btn btn-primary"
			type="submit"
			aria-disabled={saving || !canSave}
			data-testid="edit-food-save"
		>{m('nutrition.editSave')}</button>
	</div>
</form>

<style>
	.food-entry-editor,
	.fields {
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
	}
	.figures {
		display: grid;
		grid-template-columns: repeat(auto-fit, minmax(min(8rem, 100%), 1fr));
		gap: var(--space-md);
	}
	.field-error {
		font-size: 0.8rem;
		line-height: 1.45;
		color: var(--color-danger-text);
	}
	.field-error:empty {
		display: none;
	}
	.actions {
		display: flex;
		justify-content: flex-end;
		gap: var(--space-sm);
	}
</style>
