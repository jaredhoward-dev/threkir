<script lang="ts">
	import { onMount, untrack } from 'svelte';
	import {
		createSessionPlan,
		updateSessionPlan,
		fetchSessionPlan,
		fetchSessionMovementNames,
		type SessionPlanInput,
		type SessionPlanItemInput
	} from '#lib/core/data.ts';
	import type { SessionPlanWithItems } from '#lib/types.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import {
		expandSessionSteps,
		MAX_SESSION_ROUNDS,
		type SessionItemKind,
		type SessionPlanInput as ExpandInput
	} from '#lib/social/session_steps.ts';
	import { trackDirty } from '#lib/core/form_dirty.ts';
	import { savableSessionItems } from '#lib/social/session_plan_items.ts';
	import UnsavedChangesGuard from './UnsavedChangesGuard.svelte';
	import { SESSION_CHECKIN_LABEL_MAX } from '#lib/social/session_checkin.ts';

	interface Props {
		existing?: SessionPlanWithItems | null;
		/// When set on a create (no `existing`), the new plan is club-owned — it
		/// lands directly as a club session template instead of a personal plan.
		clubId?: string | null;
		oncreated?: (id: string) => void;
		onupdated?: () => void;
		oncancel: () => void;
	}

	let { existing = null, clubId = null, oncreated, onupdated, oncancel }: Props = $props();
	const uid = $props.id();

	type EditBlock = {
		id?: string;
		name: string;
		rounds: number;
		rest_between_s: string;
		rest_between_rounds_s: string;
	};
	type EditItem = {
		id?: string;
		movement_name: string;
		kind: SessionItemKind;
		duration_s: string;
		reps: string;
		per_side: boolean;
		tempo: string;
		cue: string;
		block_index: number | null;
	};

	function initBlocks(src: SessionPlanWithItems | null): EditBlock[] {
		if (!src) return [];
		return [...src.blocks]
			.sort((a, b) => a.position - b.position)
			.map((b) => ({
				id: b.id,
				name: b.name ?? '',
				rounds: b.rounds,
				rest_between_s: b.rest_between_s == null ? '' : String(b.rest_between_s),
				rest_between_rounds_s:
					b.rest_between_rounds_s == null ? '' : String(b.rest_between_rounds_s)
			}));
	}

	function initItems(src: SessionPlanWithItems | null): EditItem[] {
		if (!src || src.items.length === 0) {
			return [emptyItem()];
		}
		const orderedBlocks = [...src.blocks].sort((a, b) => a.position - b.position);
		const blockIndexById = new Map(orderedBlocks.map((b, i) => [b.id, i]));
		return [...src.items]
			.sort((a, b) => a.position - b.position)
			.map((it) => ({
				id: it.id,
				movement_name: it.movement_name,
				kind: it.kind,
				duration_s: it.duration_s == null ? '' : String(it.duration_s),
				reps: it.reps == null ? '' : String(it.reps),
				per_side: it.per_side,
				tempo: it.tempo ?? '',
				cue: it.cue ?? '',
				block_index: it.block_id == null ? null : (blockIndexById.get(it.block_id) ?? null)
			}));
	}

	function emptyItem(): EditItem {
		return {
			movement_name: '',
			kind: 'hold',
			duration_s: '',
			reps: '',
			per_side: false,
			tempo: '',
			cue: '',
			block_index: null
		};
	}

	function formFrom(src: SessionPlanWithItems | null) {
		return {
			title: src?.title ?? '',
			discipline: src?.discipline ?? '',
			equipment: src?.equipment ?? '',
			isPublic: src?.is_public ?? false,
			waitBetweenSteps: src?.wait_between_steps ?? true,
			askCheckin: !!src?.checkin_label,
			checkinLabel: src?.checkin_label ?? t('session.checkin.defaultLabel'),
			blocks: initBlocks(src),
			items: initItems(src)
		};
	}

	const initial = untrack(() => formFrom(existing));
	let title = $state(initial.title);
	let discipline = $state(initial.discipline);
	let equipment = $state(initial.equipment);
	let isPublic = $state(initial.isPublic);
	let waitBetweenSteps = $state(initial.waitBetweenSteps);
	let askCheckin = $state(initial.askCheckin);
	let checkinLabel = $state(initial.checkinLabel);
	let blocks = $state<EditBlock[]>(initial.blocks);
	let items = $state<EditItem[]>(initial.items);
	let saving = $state(false);

	/// The version this form was filled from, which a save has to still find.
	let baseUpdatedAt = untrack(() => existing?.updated_at ?? null);
	/// A save found the plan changed or deleted meanwhile. Nothing was written
	/// and the form keeps everything typed until the reader picks a way out.
	let conflict = $state<{ kind: 'changed'; updatedAt: string } | { kind: 'gone' } | null>(null);
	let movementSuggestions = $state<string[]>([]);

	const dirty = trackDirty(() => ({
		title,
		discipline,
		equipment,
		isPublic,
		waitBetweenSteps,
		askCheckin,
		checkinLabel,
		blocks: blocks.map((b) => ({ ...b })),
		items: items.map((i) => ({ ...i })),
	}));

	onMount(async () => {
		movementSuggestions = await fetchSessionMovementNames();
	});

	function parseIntOrNull(raw: string): number | null {
		const n = Number.parseInt(raw, 10);
		return Number.isFinite(n) && n > 0 ? n : null;
	}

	// A rest keeps 0 (between rounds, 0 means "no rest" rather than "fall back
	// to the rest between moves"), so it cannot share parseIntOrNull.
	function parseRestOrNull(raw: string | number, max: number): number | null {
		const n = Number.parseInt(String(raw), 10);
		return Number.isFinite(n) && n >= 0 ? Math.min(n, max) : null;
	}

	function clampRounds(raw: number): number {
		const n = Math.floor(Number(raw));
		return Number.isFinite(n) ? Math.min(Math.max(n, 1), MAX_SESSION_ROUNDS) : 1;
	}

	function blockInput(b: EditBlock) {
		return {
			rounds: clampRounds(b.rounds),
			rest_between_s: parseRestOrNull(b.rest_between_s, 600),
			rest_between_rounds_s: parseRestOrNull(b.rest_between_rounds_s, 1800)
		};
	}

	const estMinutes = $derived.by(() => {
		const expandInput: ExpandInput = {
			blocks: blocks.map((b, i) => ({ id: `b${i}`, position: i, name: null, ...blockInput(b) })),
			items: items.map((it, i) => ({
				id: `i${i}`,
				block_id: it.block_index === null ? null : `b${it.block_index}`,
				position: i,
				movement_name: it.movement_name,
				kind: it.kind,
				duration_s: parseIntOrNull(it.duration_s),
				reps: parseIntOrNull(it.reps),
				per_side: it.kind !== 'rest' && it.per_side,
				tempo: null,
				cue: null
			}))
		};
		return Math.round(expandSessionSteps(expandInput).totalS / 60);
	});

	function addBlock() {
		blocks = [...blocks, { name: '', rounds: 1, rest_between_s: '', rest_between_rounds_s: '' }];
	}

	function removeBlock(index: number) {
		blocks = blocks.filter((_, i) => i !== index);
		// Re-point items: drop the removed block, shift higher indices down.
		items = items.map((it) => {
			if (it.block_index === null) return it;
			if (it.block_index === index) return { ...it, block_index: null };
			if (it.block_index > index) return { ...it, block_index: it.block_index - 1 };
			return it;
		});
	}

	function addItem() {
		items = [...items, emptyItem()];
	}

	function removeItem(index: number) {
		items = items.filter((_, i) => i !== index);
		if (items.length === 0) items = [emptyItem()];
	}

	async function keepMine() {
		if (conflict?.kind !== 'changed') return;
		baseUpdatedAt = conflict.updatedAt;
		await save();
	}

	async function loadLatest() {
		if (!existing || saving) return;
		saving = true;
		try {
			const latest = await fetchSessionPlan(existing.id);
			if (!latest) {
				conflict = { kind: 'gone' };
				return;
			}
			({
				title,
				discipline,
				equipment,
				isPublic,
				waitBetweenSteps,
				askCheckin,
				checkinLabel,
				blocks,
				items
			} = formFrom(latest));
			baseUpdatedAt = latest.updated_at;
			conflict = null;
			dirty.rebaseline();
		} catch (e) {
			console.error('session reload failed', e);
			showToast(t('session.loadLatestFailed'), 'error');
		} finally {
			saving = false;
		}
	}

	async function save() {
		const trimmedTitle = title.trim();
		if (!trimmedTitle) {
			showToast(t('session.titleRequired'), 'error');
			return;
		}
		const validItems = savableSessionItems(items);
		if (validItems.length === 0) {
			showToast(t('session.itemRequired'), 'error');
			return;
		}

		if (validItems.some((it) => it.kind === 'rest' && parseIntOrNull(it.duration_s) === null)) {
			showToast(t('session.restDurationRequired'), 'error');
			return;
		}

		const itemInputs: SessionPlanItemInput[] = validItems.map((it) => ({
			id: it.id ?? null,
			movement_name: it.movement_name,
			kind: it.kind,
			duration_s: it.kind === 'reps' ? null : parseIntOrNull(it.duration_s),
			reps: it.kind === 'reps' ? parseIntOrNull(it.reps) : null,
			per_side: it.kind !== 'rest' && it.per_side,
			tempo: it.tempo.trim() || null,
			cue: it.cue.trim() || null,
			block_index: it.block_index
		}));

		const input: SessionPlanInput = {
			title: trimmedTitle,
			discipline: discipline.trim() || null,
			equipment: equipment.trim() || null,
			is_public: isPublic,
			wait_between_steps: waitBetweenSteps,
			checkin_label: askCheckin
				? checkinLabel.trim().slice(0, SESSION_CHECKIN_LABEL_MAX) ||
					t('session.checkin.defaultLabel')
				: null,
			club_id: existing?.club_id ?? clubId,
			est_duration_min: estMinutes > 0 ? estMinutes : null,
			blocks: blocks.map((b) => ({
				id: b.id ?? null,
				name: b.name.trim() || null,
				...blockInput(b)
			})),
			items: itemInputs
		};

		saving = true;
		try {
			if (existing && baseUpdatedAt !== null && conflict?.kind !== 'gone') {
				const result = await updateSessionPlan(existing.id, baseUpdatedAt, input);
				if (result.status === 'changed') {
					conflict = { kind: 'changed', updatedAt: result.updatedAt };
					return;
				}
				if (result.status === 'gone') {
					conflict = { kind: 'gone' };
					return;
				}
				conflict = null;
				showToast(t('session.saved'), 'success');
				dirty.rebaseline();
				onupdated?.();
			} else {
				const id = await createSessionPlan(input);
				showToast(t('session.saved'), 'success');
				dirty.rebaseline();
				oncreated?.(id);
			}
		} catch (e) {
			console.error('session save failed', e);
			showToast(t('session.saveFailed'), 'error');
		} finally {
			saving = false;
		}
	}
</script>

<UnsavedChangesGuard isDirty={dirty.isDirty} />

<div class="editor-form session-editor">
	<datalist id="session-movement-suggestions">
		{#each movementSuggestions as s (s)}
			<option value={s}></option>
		{/each}
	</datalist>

	<div class="field">
		<label>
			<span class="section-label">{t('session.titleLabel')}</span>
			<input
				type="text"
				bind:value={title}
				maxlength="120"
				aria-describedby="{uid}-title-hint"
			/>
		</label>
		<span class="field-hint" id="{uid}-title-hint">{t('session.titleHint')}</span>
	</div>

	<div class="row">
		<div class="field">
			<label>
				<span class="section-label">{t('session.discipline')}</span>
				<input
					type="text"
					bind:value={discipline}
					placeholder={t('session.disciplinePlaceholder')}
					aria-describedby="{uid}-discipline-hint"
				/>
			</label>
			<span class="field-hint" id="{uid}-discipline-hint">{t('session.disciplineHint')}</span>
		</div>
		<div class="field">
			<label>
				<span class="section-label">{t('session.equipment')}</span>
				<input
					type="text"
					bind:value={equipment}
					placeholder={t('session.equipmentPlaceholder')}
					aria-describedby="{uid}-equipment-hint"
				/>
			</label>
			<span class="field-hint" id="{uid}-equipment-hint">{t('session.equipmentHint')}</span>
		</div>
	</div>

	<label class="toggle-row">
		<input type="checkbox" bind:checked={isPublic} />
		<span>
			<strong>{t('session.makePublic')}</strong>
			<span class="hint">{t('session.makePublicHint')}</span>
		</span>
	</label>

	<label class="toggle-row">
		<input
			type="checkbox"
			bind:checked={waitBetweenSteps}
			data-testid="session-wait-between-steps"
		/>
		<span>
			<strong>{t('session.waitBetweenSteps')}</strong>
			<span class="hint">{t('session.waitBetweenStepsHint')}</span>
		</span>
	</label>

	<label class="toggle-row">
		<input type="checkbox" bind:checked={askCheckin} data-testid="session-ask-checkin" />
		<span>
			<strong>{t('session.checkin.ask')}</strong>
			<span class="hint">{t('session.checkin.askHint')}</span>
		</span>
	</label>
	{#if askCheckin}
		<div class="field">
			<label>
				<span class="section-label">{t('session.checkin.labelField')}</span>
				<input
					type="text"
					bind:value={checkinLabel}
					maxlength={SESSION_CHECKIN_LABEL_MAX}
					aria-describedby="{uid}-checkin-hint"
					data-testid="session-checkin-label"
				/>
			</label>
			<span class="field-hint" id="{uid}-checkin-hint">{t('session.checkin.labelHint')}</span>
		</div>
	{/if}

	<section>
		<header class="section-head">
			<h3>{t('session.blocks')}</h3>
			<button type="button" class="btn btn-sm btn-outline" onclick={addBlock}>
				{t('session.addBlock')}
			</button>
		</header>
		<span class="field-hint" id="{uid}-block-hint">{t('session.blockNameHint')}</span>
		{#each blocks as block, bi (bi)}
			<div class="block-row">
				<input
					type="text"
					bind:value={block.name}
					placeholder={t('session.blockNamePlaceholder')}
					aria-label={t('session.blockName')}
					aria-describedby="{uid}-block-hint"
				/>
				<button
					class="icon-btn"
					type="button"
					onclick={() => removeBlock(bi)}
					aria-label={t('session.removeBlock')}
				>
					<span class="material-symbols" aria-hidden="true">close</span>
				</button>
			</div>
			<div class="block-grid">
				<label class="field">
					<span class="section-label">{t('session.rounds')}</span>
					<input
						type="number"
						min="1"
						max={MAX_SESSION_ROUNDS}
						step="1"
						bind:value={block.rounds}
						aria-describedby="{uid}-rounds-hint"
						data-testid="session-block-rounds"
					/>
				</label>
				<label class="field">
					<span class="section-label">{t('session.restBetween')}</span>
					<input
						type="number"
						min="0"
						max="600"
						bind:value={block.rest_between_s}
						aria-describedby="{uid}-rest-hint"
						data-testid="session-block-rest"
					/>
				</label>
				<label class="field">
					<span class="section-label">{t('session.restBetweenRounds')}</span>
					<input
						type="number"
						min="0"
						max="1800"
						bind:value={block.rest_between_rounds_s}
						aria-describedby="{uid}-rest-hint"
						data-testid="session-block-rest-rounds"
					/>
				</label>
			</div>
		{/each}
		{#if blocks.length > 0}
			<span class="field-hint" id="{uid}-rounds-hint">{t('session.roundsHint')}</span>
			<span class="field-hint" id="{uid}-rest-hint">{t('session.restHint')}</span>
		{/if}
	</section>

	<section>
		<header class="section-head">
			<h3>{t('session.items')}</h3>
			<button type="button" class="btn btn-sm btn-outline" onclick={addItem}>
				{t('session.addItem')}
			</button>
		</header>
		<span class="field-hint">{t('session.partsHint')}</span>
		{#each items as item, ii (ii)}
			<div class="item-card">
				<div class="item-head">
					<input
						class="grow"
						type="text"
						list="session-movement-suggestions"
						bind:value={item.movement_name}
						placeholder={t('session.movementPlaceholder')}
						aria-label={t('session.movementName')}
						aria-describedby="{uid}-movement-hint"
					/>
					<button
						class="icon-btn"
						type="button"
						onclick={() => removeItem(ii)}
						aria-label={t('session.removeItem')}
					>
						<span class="material-symbols" aria-hidden="true">close</span>
					</button>
				</div>
				{#if ii === 0}
					<span class="field-hint" id="{uid}-movement-hint">{t('session.movementHint')}</span>
				{/if}
				<div class="item-grid">
					<label class="field">
						<span class="section-label">{t('session.kind')}</span>
						<select bind:value={item.kind} aria-describedby="{uid}-item-grid-hint">
							<option value="hold">{t('session.kindHold')}</option>
							<option value="reps">{t('session.kindReps')}</option>
							<option value="flow">{t('session.kindFlow')}</option>
							<option value="rest">{t('session.kindRest')}</option>
						</select>
					</label>
					{#if item.kind === 'reps'}
						<label class="field">
							<span class="section-label">{t('session.reps')}</span>
							<input
								type="number"
								min="0"
								bind:value={item.reps}
								aria-describedby="{uid}-item-grid-hint"
							/>
						</label>
					{:else}
						<label class="field">
							<span class="section-label">{t('session.durationSec')}</span>
							<input
								type="number"
								min="0"
								bind:value={item.duration_s}
								aria-describedby="{uid}-item-grid-hint"
							/>
						</label>
					{/if}
					<label class="field">
						<span class="section-label">{t('session.inBlock')}</span>
						<select bind:value={item.block_index} aria-describedby="{uid}-item-grid-hint">
							<option value={null}>{t('session.noBlock')}</option>
							{#each blocks as block, bi (bi)}
								<option value={bi}>{block.name.trim() || `#${bi + 1}`}</option>
							{/each}
						</select>
					</label>
				</div>
				{#if ii === 0}
					<span class="field-hint" id="{uid}-item-grid-hint">{t('session.itemGridHint')}</span>
				{/if}
				<div class="item-row">
					<label class="checkbox">
						<input
							type="checkbox"
							disabled={item.kind === 'rest'}
							bind:checked={item.per_side}
							aria-describedby="{uid}-item-row-hint"
						/>
						<span>{t('session.perSide')}</span>
					</label>
					<input
						class="grow"
						type="text"
						bind:value={item.tempo}
						placeholder={t('session.tempoPlaceholder')}
						aria-label={t('session.tempo')}
						aria-describedby="{uid}-item-row-hint"
					/>
				</div>
				<input
					type="text"
					bind:value={item.cue}
					placeholder={t('session.cuePlaceholder')}
					aria-label={t('session.cue')}
					aria-describedby="{uid}-item-row-hint"
				/>
				{#if ii === 0}
					<span class="field-hint" id="{uid}-item-row-hint">{t('session.itemRowHint')}</span>
				{/if}
			</div>
		{/each}
	</section>

	<p class="est">{t('session.estDuration', { minutes: estMinutes })}</p>

	{#if conflict}
		<div class="conflict" role="alert" data-testid="session-conflict">
			<strong>
				{conflict.kind === 'changed' ? t('session.changedTitle') : t('session.goneTitle')}
			</strong>
			<p>{conflict.kind === 'changed' ? t('session.changedBody') : t('session.goneBody')}</p>
		</div>
	{/if}

	<div class="actions">
		<button type="button" class="btn btn-outline" onclick={oncancel} disabled={saving}>
			{t('session.cancel')}
		</button>
		{#if conflict?.kind === 'changed'}
			<button
				type="button"
				class="btn btn-outline"
				onclick={loadLatest}
				disabled={saving}
				data-testid="session-load-latest"
			>
				{t('session.loadLatest')}
			</button>
			<button
				type="button"
				class="btn btn-primary"
				onclick={keepMine}
				disabled={saving}
				data-testid="session-keep-mine"
			>
				{t('session.keepMine')}
			</button>
		{:else}
			<button type="button" class="btn btn-primary" onclick={save} disabled={saving}>
				{conflict ? t('session.saveAsNew') : t('session.save')}
			</button>
		{/if}
	</div>
</div>

<style>
	.session-editor {
		gap: var(--space-lg);
	}

	/* The shared layer supplies field chrome; movement cards need a fixed
	   control height + tabular numerals on top. */
	.session-editor input[type='text'],
	.session-editor input[type='number'],
	.session-editor select {
		height: 2.4rem;
		transition: border-color var(--transition-fast);
	}
	.session-editor input[type='number'] {
		font-variant-numeric: tabular-nums;
	}

	.field {
		flex: 1;
		min-width: 0;
	}

	/* Title / discipline / equipment cap so a single field doesn't stretch
	   the full editor width on a wide viewport. */
	.row {
		display: flex;
		gap: var(--space-md);
		flex-wrap: wrap;
	}

	.grow {
		flex: 1;
	}

	.editor-form .checkbox {
		flex-direction: row;
		align-items: center;
		gap: var(--space-xs);
		font-size: 0.85rem;
		font-weight: 400;
		color: var(--color-text-secondary);
		white-space: nowrap;
		cursor: pointer;
	}
	.checkbox input {
		width: auto;
		accent-color: var(--color-primary);
	}

	.section-head {
		display: flex;
		justify-content: space-between;
		align-items: center;
		margin-bottom: var(--space-sm);
	}
	.section-head h3 {
		margin: 0;
		font-size: 1rem;
		font-weight: 700;
	}

	/* A hint standing in a section, not in a flex .field, is an inline span:
	   without this it sat flush on the first block's name, and the two hints
	   after the blocks ran into one line. */
	section > .field-hint {
		display: block;
		margin-bottom: var(--space-md);
	}

	.block-row {
		display: flex;
		gap: var(--space-sm);
		align-items: center;
		margin-bottom: var(--space-sm);
	}

	.block-grid {
		display: grid;
		grid-template-columns: repeat(3, minmax(0, 1fr));
		gap: var(--space-md);
		margin-bottom: var(--space-md);
	}

	.item-card {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
		padding: var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		background: var(--color-bg-secondary);
		margin-bottom: var(--space-md);
	}
	.item-head {
		display: flex;
		gap: var(--space-sm);
		align-items: center;
	}
	/* Type / Seconds / Block share one row and line up across movement cards. */
	.item-grid {
		display: grid;
		grid-template-columns: repeat(3, minmax(0, 1fr));
		gap: var(--space-md);
	}
	.item-row {
		display: flex;
		gap: var(--space-md);
		align-items: center;
		flex-wrap: wrap;
	}

	.icon-btn {
		background: none;
		border: none;
		cursor: pointer;
		color: var(--color-text-tertiary);
		padding: var(--space-2xs);
		border-radius: var(--radius-sm);
		display: inline-flex;
		align-items: center;
		justify-content: center;
		flex-shrink: 0;
	}
	.icon-btn:hover {
		color: var(--color-danger-text);
		background: var(--color-danger-light);
	}
	.icon-btn:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 1px;
	}

	.est {
		color: var(--color-text-secondary);
		font-size: 0.9rem;
		margin: 0;
	}

	.conflict {
		padding: var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		background: var(--color-bg-secondary);
	}
	.conflict p {
		margin: var(--space-xs) 0 0;
		color: var(--color-text-secondary);
		font-size: 0.9rem;
	}

	.actions {
		flex-wrap: wrap;
		padding-top: var(--space-md);
		border-top: 1px solid var(--color-border);
	}

	@media (max-width: 560px) {
		.item-grid,
		.block-grid {
			grid-template-columns: repeat(2, minmax(0, 1fr));
		}
		.row {
			flex-direction: column;
		}
	}
</style>
