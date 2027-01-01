<script lang="ts">
	import { charLimit, refuseTooLong } from '#lib/util/char_limit.svelte.ts';
	import { onMount, tick, untrack } from 'svelte';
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
	import ExerciseDemoLink from '#lib/components/ExerciseDemoLink.svelte';
	import { exerciseDemoLibrary } from '#lib/exercise_demos/use_library.svelte.ts';
	import {
		expandSessionSteps,
		MAX_SESSION_REPEATS,
		MAX_SESSION_ROUNDS,
		type SessionItemKind,
		type SessionSideOrder,
		type SessionPlanInput as ExpandInput
	} from '#lib/social/session_steps.ts';
	import { trackDirty } from '#lib/core/form_dirty.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { sessionAmount, sessionBlockMeta } from '#lib/social/session_step_label.ts';
	import {
		MAX_SESSION_REPEAT_REST_S,
		savableSessionItems,
		sessionRepeatFields
	} from '#lib/social/session_plan_items.ts';
	import UnsavedChangesGuard from './UnsavedChangesGuard.svelte';
	import { SESSION_CHECKIN_LABEL_MAX } from '#lib/social/session_checkin.ts';

	const SESSION_TITLE_MAX = 120;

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
	const demos = exerciseDemoLibrary();

	/// `key` names a row while the form is open, so a row that moves keeps its
	/// focus and its open panel. It is never saved.
	type EditBlock = {
		key: number;
		id?: string;
		name: string;
		rounds: number;
		rest_between_s: string;
		rest_between_rounds_s: string;
	};
	type EditItem = {
		key: number;
		id?: string;
		movement_name: string;
		kind: SessionItemKind;
		duration_s: string;
		reps: string;
		per_side: boolean;
		tempo: string;
		cue: string;
		repeats: number;
		rest_s: string;
		side_order: SessionSideOrder;
		block_index: number | null;
	};

	const SIDE_ORDERS = [
		['alternate', 'session.sideOrderAlternate'],
		['halfway', 'session.sideOrderHalfway']
	] as const;

	const KINDS = [
		['hold', 'session.kindHold'],
		['reps', 'session.kindReps'],
		['flow', 'session.kindFlow'],
		['rest', 'session.kindRest']
	] as const;

	let nextKey = 0;

	function initBlocks(src: SessionPlanWithItems | null): EditBlock[] {
		if (!src) return [];
		return [...src.blocks]
			.sort((a, b) => a.position - b.position)
			.map((b) => ({
				key: nextKey++,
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
				key: nextKey++,
				id: it.id,
				movement_name: it.movement_name,
				kind: it.kind,
				duration_s: it.duration_s == null ? '' : String(it.duration_s),
				reps: it.reps == null ? '' : String(it.reps),
				per_side: it.per_side,
				tempo: it.tempo ?? '',
				cue: it.cue ?? '',
				repeats: it.repeats,
				rest_s: it.rest_s == null ? '' : String(it.rest_s),
				side_order: it.side_order,
				block_index: it.block_id == null ? null : (blockIndexById.get(it.block_id) ?? null)
			}));
	}

	function emptyItem(blockIndex: number | null = null): EditItem {
		return {
			key: nextKey++,
			movement_name: '',
			kind: 'hold',
			duration_s: '',
			reps: '',
			per_side: false,
			tempo: '',
			cue: '',
			repeats: 1,
			rest_s: '',
			side_order: 'alternate',
			block_index: blockIndex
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
	/// The one row or block whose fields show. A new plan opens on its first
	/// movement; an existing one opens closed, so it reads as a list.
	let open = $state<string | null>(untrack(() => (existing ? null : `item-${initial.items[0].key}`)));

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
		blocks: blocks.map(({ key: _key, ...b }) => b),
		items: items.map(({ key: _key, ...i }) => i),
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
				cue: null,
				...sessionRepeatFields(it)
			}))
		};
		return Math.round(expandSessionSteps(expandInput).totalS / 60);
	});

	/// The movements under each block, each with its index in `items`. Items in
	/// no block run last, and have a card only while there are some, or while
	/// the plan has no blocks at all.
	const groups = $derived.by(() => {
		const rows = (blockIndex: number | null) =>
			items.map((item, index) => ({ item, index })).filter((r) => r.item.block_index === blockIndex);
		const list: { blockIndex: number | null; block: EditBlock | null; rows: ReturnType<typeof rows> }[] =
			blocks.map((block, bi) => ({ blockIndex: bi, block, rows: rows(bi) }));
		const loose = rows(null);
		if (loose.length > 0 || blocks.length === 0) {
			list.push({ blockIndex: null, block: null, rows: loose });
		}
		return list;
	});

	const optionsSummary = $derived(
		[
			discipline.trim(),
			equipment.trim(),
			waitBetweenSteps ? t('session.optWaits') : t('session.optRunsOn'),
			askCheckin ? t('session.optCheckin') : '',
			isPublic ? t('session.public') : t('session.private')
		]
			.filter(Boolean)
			.join(' · ')
	);

	/// The row that took a removed one's place, or the last when it was last.
	const rowAt = (testid: string, at: number, none: string) => () => {
		const rows = document.querySelectorAll<HTMLElement>(`[data-testid="${testid}"]`);
		return rows[Math.min(at, rows.length - 1)] ?? document.querySelector<HTMLElement>(none);
	};
	const shownAt = (index: number) => groups.flatMap((g) => g.rows).findIndex((row) => row.index === index);

	function toggleOpen(id: string) {
		open = open === id ? null : id;
	}

	async function openAndFocus(id: string) {
		open = id;
		await tick();
		document.getElementById(`${uid}-${id}-name`)?.focus();
	}

	const untouched = (it: EditItem) =>
		it.id === undefined &&
		it.kind === 'hold' &&
		!it.per_side &&
		sessionRepeatFields(it).repeats === 1 &&
		[it.movement_name, it.duration_s, it.reps, it.tempo, it.cue].every((v) => !String(v ?? '').trim());

	function addBlock() {
		const block: EditBlock = {
			key: nextKey++,
			name: '',
			rounds: 1,
			rest_between_s: '',
			rest_between_rounds_s: ''
		};
		blocks = [...blocks, block];
		// The empty movement a new plan starts with belongs in its first block,
		// not in a card of its own after it.
		if (blocks.length === 1 && items.every(untouched)) {
			items = items.map((it) => ({ ...it, block_index: 0 }));
		}
		void openAndFocus(`block-${block.key}`);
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
		open = null;
	}

	function addItem(blockIndex: number | null) {
		const item = emptyItem(blockIndex);
		items = [...items, item];
		void openAndFocus(`item-${item.key}`);
	}

	function duplicateItem(index: number) {
		const { id: _id, ...rest } = $state.snapshot(items[index]);
		const copy = { ...rest, key: nextKey++ };
		items = [...items.slice(0, index + 1), copy, ...items.slice(index + 1)];
		void openAndFocus(`item-${copy.key}`);
	}

	function removeItem(index: number) {
		items = items.filter((_, i) => i !== index);
		if (items.length === 0) items = [emptyItem()];
		open = null;
	}

	/// Where Up or Down takes a movement: past its neighbour in the block, or
	/// into the block before or after once it is at the edge. Null at the ends.
	function moveTarget(index: number, by: -1 | 1): EditItem[] | null {
		const gi = groups.findIndex((g) => g.blockIndex === items[index].block_index);
		const row = groups[gi].rows.findIndex((r) => r.index === index);
		const neighbour = groups[gi].rows[row + by];
		if (neighbour) {
			const next = [...items];
			[next[index], next[neighbour.index]] = [next[neighbour.index], next[index]];
			return next;
		}
		const into = groups[gi + by];
		if (!into) return null;
		const moved = { ...items[index], block_index: into.blockIndex };
		const others = items.filter((_, i) => i !== index);
		return by < 0 ? [...others, moved] : [moved, ...others];
	}

	function moveItem(index: number, by: -1 | 1) {
		items = moveTarget(index, by) ?? items;
	}

	/// The buttons a save, a conflict and its answers swap between.
	const SAVE_ROW = ['[data-testid="session-load-latest"]', '[data-testid="session-save"]'];

	async function keepMine() {
		if (saving) return;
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
			open = null;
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
		if (refuseTooLong([title, SESSION_TITLE_MAX], [askCheckin ? checkinLabel : null, SESSION_CHECKIN_LABEL_MAX])) return;
		if (saving) return;
		const trimmedTitle = title.trim();
		if (!trimmedTitle) {
			showToast(t('session.titleRequired'), 'error');
			document.getElementById(`${uid}-title`)?.focus();
			return;
		}
		const validItems = savableSessionItems(items);
		if (validItems.length === 0) {
			showToast(t('session.itemRequired'), 'error');
			return;
		}

		const restWithoutTime = validItems.find(
			(it) => it.kind === 'rest' && parseIntOrNull(it.duration_s) === null
		);
		if (restWithoutTime) {
			open = `item-${restWithoutTime.key}`;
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
			...sessionRepeatFields(it),
			block_index: it.block_index
		}));

		const input: SessionPlanInput = {
			title: trimmedTitle,
			discipline: discipline.trim() || null,
			equipment: equipment.trim() || null,
			is_public: isPublic,
			wait_between_steps: waitBetweenSteps,
			checkin_label: askCheckin
				? checkinLabel.trim() ||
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
			<span class="field-label">{t('session.titleLabel')}</span>
			<input
				id="{uid}-title"
				type="text"
				bind:value={title}
				{@attach charLimit(SESSION_TITLE_MAX, () => title)}
				aria-describedby="{uid}-title-hint"
			/>
		</label>
		<span class="field-hint" id="{uid}-title-hint">{t('session.titleHint')}</span>
	</div>

	<details class="options" data-testid="session-options">
		<summary>
			<span class="options-title">{t('session.options')}</span>
			<span class="options-summary" data-testid="session-options-summary">{optionsSummary}</span>
			<span class="material-symbols chevron" aria-hidden="true">expand_more</span>
		</summary>
		<div class="options-body">
			<div class="pair">
				<div class="field">
					<label>
						<span class="field-label">{t('session.discipline')}</span>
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
						<span class="field-label">{t('session.equipment')}</span>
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
						<span class="field-label">{t('session.checkin.labelField')}</span>
						<input
							type="text"
							bind:value={checkinLabel}
							{@attach charLimit(SESSION_CHECKIN_LABEL_MAX, () => checkinLabel)}
							aria-describedby="{uid}-checkin-hint"
							data-testid="session-checkin-label"
						/>
					</label>
					<span class="field-hint" id="{uid}-checkin-hint">{t('session.checkin.labelHint')}</span>
				</div>
			{/if}

			<label class="toggle-row">
				<input type="checkbox" bind:checked={isPublic} />
				<span>
					<strong>{t('session.makePublic')}</strong>
					<span class="hint">{t('session.makePublicHint')}</span>
				</span>
			</label>
		</div>
	</details>

	<p class="field-hint parts" id="{uid}-parts-hint">{t('session.partsHint')}</p>

	{#each groups as group (group.block?.key ?? 'loose')}
		{const block = $derived(group.block)}
		{const bi = $derived(group.blockIndex)}
		{const blockName = $derived(block
			? block.name.trim() || t('session.blockNumber', { n: (bi ?? 0) + 1 })
			: blocks.length > 0
				? t('session.noBlock')
				: t('session.items'))}
		{const blockId = $derived(`block-${block?.key}`)}
		<section class="block" aria-label={blockName} data-testid="session-block">
			<header class="block-head">
				<div>
					<h3>{blockName}</h3>
					{#if block}
						<p class="block-meta">
							{sessionBlockMeta(t, {
								rounds: clampRounds(block.rounds),
								restBetweenS: parseRestOrNull(block.rest_between_s, 600) ?? 0,
								restBetweenRoundsS:
									parseRestOrNull(block.rest_between_rounds_s, 1800) ??
									parseRestOrNull(block.rest_between_s, 600) ??
									0
							})}
						</p>
					{/if}
				</div>
				{#if block}
					<button
						type="button"
						class={['icon-btn', { active: open === blockId }]}
						aria-label={t('session.editBlock', { name: blockName })}
						aria-expanded={open === blockId}
						onclick={() => toggleOpen(blockId)}
						data-testid="session-edit-block"
					>
						<span class="material-symbols" aria-hidden="true">tune</span>
					</button>
				{/if}
			</header>

			{#if block && bi !== null && open === blockId}
				<div class="panel" data-testid="session-block-panel">
					<div class="field">
						<label>
							<span class="field-label">{t('session.blockName')}</span>
							<input
								id="{uid}-{blockId}-name"
								type="text"
								bind:value={blocks[bi].name}
								placeholder={t('session.blockNamePlaceholder')}
								aria-describedby="{uid}-block-hint"
							/>
						</label>
						<span class="field-hint" id="{uid}-block-hint">{t('session.blockNameHint')}</span>
					</div>
					<div class="field">
						<label>
							<span class="field-label">{t('session.rounds')}</span>
							<input
								type="number"
								min="1"
								max={MAX_SESSION_ROUNDS}
								step="1"
								bind:value={blocks[bi].rounds}
								aria-describedby="{uid}-rounds-hint"
								data-testid="session-block-rounds"
							/>
						</label>
						<span class="field-hint" id="{uid}-rounds-hint">{t('session.roundsHint')}</span>
					</div>
					<div class="field">
						<div class="pair">
							<label>
								<span class="field-label">{t('session.restBetween')}</span>
								<input
									type="number"
									min="0"
									max="600"
									bind:value={blocks[bi].rest_between_s}
									aria-describedby="{uid}-rest-hint"
									data-testid="session-block-rest"
								/>
							</label>
							<label>
								<span class="field-label">{t('session.restBetweenRounds')}</span>
								<input
									type="number"
									min="0"
									max="1800"
									bind:value={blocks[bi].rest_between_rounds_s}
									aria-describedby="{uid}-rest-hint"
									data-testid="session-block-rest-rounds"
								/>
							</label>
						</div>
						<span class="field-hint" id="{uid}-rest-hint">{t('session.restHint')}</span>
					</div>
					<div class="panel-foot">
						<button type="button" class="text-danger" onclick={handsFocus(() => removeBlock(bi), rowAt('session-edit-block', bi, '.add-block'))}>
							{t('session.removeBlock')}
						</button>
					</div>
				</div>
			{/if}

			{#each group.rows as { item, index } (item.key)}
				{const itemId = $derived(`item-${item.key}`)}
				{const times = $derived(sessionRepeatFields(item).repeats)}
				{const itemName =
					$derived(item.movement_name.trim() ||
					(item.kind === 'rest' ? t('session.rest') : t('session.newMovement')))}
				<div class="movement" data-testid="session-movement">
					<button
						type="button"
						class={['movement-toggle', { open: open === itemId }]}
						aria-expanded={open === itemId}
						onclick={() => toggleOpen(itemId)}
						data-testid="session-movement-row"
					>
						<span class="movement-name">{itemName}</span>
						<span class="movement-amount">
							{sessionAmount(t, {
								kind: item.kind,
								durationS: parseIntOrNull(item.duration_s),
								reps: parseIntOrNull(item.reps),
								perSide: item.per_side
							})}{times > 1 ? ` · ${t('session.repeatTimes', { n: times })}` : ''}
						</span>
						<span class="material-symbols chevron" aria-hidden="true">expand_more</span>
					</button>
					{#if open === itemId}
						<div class="panel">
							<label>
								<span class="field-label">{t('session.movementName')}</span>
								<input
									id="{uid}-{itemId}-name"
									type="text"
									list="session-movement-suggestions"
									bind:value={items[index].movement_name}
									placeholder={t('session.movementPlaceholder')}
									aria-describedby="{uid}-parts-hint"
								/>
							</label>
							<ExerciseDemoLink library={demos.current} name={item.movement_name} />
							<div class="field">
								<span class="field-label" id="{uid}-kind-label">{t('session.kind')}</span>
								<div
									class="kinds"
									role="radiogroup"
									aria-labelledby="{uid}-kind-label"
									aria-describedby="{uid}-kind-hint"
								>
									{#each KINDS as [kind, labelKey] (kind)}
										<label class={{ selected: item.kind === kind }}>
											<input
												type="radio"
												name="{uid}-{itemId}-kind"
												value={kind}
												bind:group={items[index].kind}
												aria-describedby="{uid}-kind-hint"
											/>
											{t(labelKey)}
										</label>
									{/each}
								</div>
								<span class="field-hint" id="{uid}-kind-hint">{t('session.itemGridHint')}</span>
							</div>
							<div class="pair amount">
								{#if item.kind === 'reps'}
									<label>
										<span class="field-label">{t('session.reps')}</span>
										<input
											type="number"
											min="0"
											bind:value={items[index].reps}
											aria-describedby="{uid}-kind-hint"
										/>
									</label>
								{:else}
									<label>
										<span class="field-label">{t('session.durationSec')}</span>
										<input
											type="number"
											min="0"
											bind:value={items[index].duration_s}
											aria-describedby="{uid}-kind-hint"
										/>
									</label>
								{/if}
								{#if item.kind !== 'rest'}
									<label class="checkbox">
										<input
											type="checkbox"
											bind:checked={items[index].per_side}
											aria-describedby="{uid}-words-hint"
										/>
										<span>{t('session.perSide')}</span>
									</label>
								{/if}
							</div>
							{#if item.kind !== 'rest'}
								<div class="field">
									<div class="pair amount">
										<label>
											<span class="field-label">{t('session.repeats')}</span>
											<input
												type="number"
												min="1"
												max={MAX_SESSION_REPEATS}
												step="1"
												bind:value={items[index].repeats}
												aria-describedby="{uid}-repeat-hint"
												data-testid="session-item-repeats"
											/>
										</label>
										{#if times > 1}
											<label>
												<span class="field-label">
													{t('session.repeatRest')}
													<span class="optional">{t('session.optional')}</span>
												</span>
												<input
													type="number"
													min="1"
													max={MAX_SESSION_REPEAT_REST_S}
													step="1"
													bind:value={items[index].rest_s}
													aria-describedby="{uid}-repeat-hint"
													data-testid="session-item-rest"
												/>
											</label>
										{/if}
									</div>
									<span class="field-hint" id="{uid}-repeat-hint">{t('session.repeatHint')}</span>
								</div>
								{#if item.per_side && times > 1}
									<div class="field">
										<span class="field-label" id="{uid}-side-order-label">
											{t('session.sideOrder')}
										</span>
										<div
											class="kinds sentences"
											role="radiogroup"
											aria-labelledby="{uid}-side-order-label"
											aria-describedby="{uid}-side-order-hint"
											data-testid="session-item-side-order"
										>
											{#each SIDE_ORDERS as [order, labelKey] (order)}
												<label class={{
													selected: item.side_order === order,
												}}>
													<input
														type="radio"
														name="{uid}-{itemId}-side-order"
														value={order}
														bind:group={items[index].side_order}
														aria-describedby="{uid}-side-order-hint"
													/>
													{t(labelKey)}
												</label>
											{/each}
										</div>
										<span class="field-hint" id="{uid}-side-order-hint">
											{t('session.sideOrderHint')}
										</span>
									</div>
								{/if}
							{/if}
							<label>
								<span class="field-label">{t('session.cue')}</span>
								<input
									type="text"
									bind:value={items[index].cue}
									placeholder={t('session.cuePlaceholder')}
									aria-describedby="{uid}-words-hint"
								/>
							</label>
							<div class="field">
								<label>
									<span class="field-label">{t('session.tempo')}</span>
									<input
										type="text"
										bind:value={items[index].tempo}
										placeholder={t('session.tempoPlaceholder')}
										aria-describedby="{uid}-words-hint"
									/>
								</label>
								<span class="field-hint" id="{uid}-words-hint">{t('session.itemRowHint')}</span>
							</div>
							<div class="panel-foot">
								<button
									type="button"
									class="icon-btn"
									aria-label={t('session.moveUp')}
									title={t('session.moveUp')}
									disabled={!moveTarget(index, -1)}
									onclick={() => moveItem(index, -1)}
								>
									<span class="material-symbols" aria-hidden="true">arrow_upward</span>
								</button>
								<button
									type="button"
									class="icon-btn"
									aria-label={t('session.moveDown')}
									title={t('session.moveDown')}
									disabled={!moveTarget(index, 1)}
									onclick={() => moveItem(index, 1)}
								>
									<span class="material-symbols" aria-hidden="true">arrow_downward</span>
								</button>
								<button
									type="button"
									class="icon-btn"
									aria-label={t('session.duplicate')}
									title={t('session.duplicate')}
									onclick={() => duplicateItem(index)}
								>
									<span class="material-symbols" aria-hidden="true">content_copy</span>
								</button>
								<button type="button" class="text-danger" onclick={handsFocus(() => removeItem(index), rowAt('session-movement-row', shownAt(index), '.add-movement'))}>
									{t('session.removeItem')}
								</button>
							</div>
						</div>
					{/if}
				</div>
			{/each}

			<button type="button" class="add-movement" onclick={() => addItem(bi)}>
				<span class="material-symbols" aria-hidden="true">add</span>{t('session.addItem')}
			</button>
		</section>
	{/each}

	<button type="button" class="btn btn-outline add-block" onclick={addBlock}>
		{t('session.addBlock')}
	</button>

	<div class="foot">
		{#if conflict}
			<div class="conflict" role="alert" data-testid="session-conflict">
				<strong>
					{conflict.kind === 'changed' ? t('session.changedTitle') : t('session.goneTitle')}
				</strong>
				<p>{conflict.kind === 'changed' ? t('session.changedBody') : t('session.goneBody')}</p>
			</div>
		{/if}
		<div class="foot-row">
			<p class="est">{t('session.estDuration', { minutes: estMinutes })}</p>
			<button type="button" class="btn btn-outline" onclick={oncancel} disabled={saving}>
				{t('session.cancel')}
			</button>
			{#if conflict?.kind === 'changed'}
				<button
					type="button"
					class="btn btn-outline"
					onclick={handsFocus(loadLatest, SAVE_ROW)}
					aria-disabled={saving}
					data-testid="session-load-latest"
				>
					{t('session.loadLatest')}
				</button>
				<button
					type="button"
					class="btn btn-primary"
					onclick={handsFocus(keepMine, SAVE_ROW)}
					aria-disabled={saving}
					data-testid="session-keep-mine"
				>
					{t('session.keepMine')}
				</button>
			{:else}
				<button type="button" class="btn btn-primary" onclick={handsFocus(save, SAVE_ROW)} aria-disabled={saving} data-testid="session-save">
					{conflict ? t('session.saveAsNew') : t('session.save')}
				</button>
			{/if}
		</div>
	</div>
</div>

<style>
	.session-editor input[type='number'] {
		font-variant-numeric: tabular-nums;
	}
	.session-editor input[type='text'],
	.session-editor input[type='number'] {
		min-height: var(--tap-target-min);
	}

	.pair {
		display: grid;
		grid-template-columns: repeat(2, minmax(0, 1fr));
		gap: var(--space-md);
		align-items: start;
	}
	.pair.amount {
		align-items: end;
	}

	.options {
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		background: var(--color-surface);
	}
	.options summary {
		display: grid;
		grid-template-columns: 1fr auto;
		align-items: center;
		min-height: var(--tap-target-min);
		padding: var(--space-sm) var(--space-md);
		cursor: pointer;
		list-style: none;
	}
	.options summary::-webkit-details-marker {
		display: none;
	}
	.options-title {
		font-weight: 600;
	}
	.options-summary {
		grid-row: 2;
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}
	.options .chevron {
		grid-area: 1 / 2 / span 2 / 3;
	}
	.options[open] .chevron,
	.movement-toggle.open .chevron {
		transform: rotate(180deg);
	}
	.chevron {
		color: var(--color-text-secondary);
		transition: transform var(--transition-fast);
	}
	.options-body {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
		padding: var(--space-xs) var(--space-md) var(--space-md);
	}

	.parts {
		margin: 0;
	}

	.block {
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
		background: var(--color-surface);
		overflow: hidden;
	}
	.block-head {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-sm);
		padding: var(--space-sm) var(--space-md);
		background: var(--color-bg-tertiary);
	}
	.block-head h3 {
		margin: 0;
		font-size: 1.05rem;
		font-weight: 700;
		overflow-wrap: anywhere;
	}
	.block-meta {
		margin: 0;
		color: var(--color-text-secondary);
		font-size: 0.875rem;
	}

	.movement-toggle,
	.add-movement {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		width: 100%;
		min-height: 3.25rem;
		padding: var(--space-sm) var(--space-md);
		border: none;
		border-top: 1px solid var(--color-bg-tertiary);
		background: none;
		color: inherit;
		font: inherit;
		text-align: start;
		cursor: pointer;
	}
	.movement-toggle:hover,
	.add-movement:hover {
		background: var(--color-bg-secondary);
	}
	.movement-toggle:focus-visible,
	.add-movement:focus-visible,
	.options summary:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: -2px;
	}
	.movement-name {
		flex: 1;
		min-width: 0;
		overflow-wrap: anywhere;
	}
	.movement-toggle.open .movement-name {
		font-weight: 600;
	}
	.movement-amount {
		color: var(--color-text-secondary);
		font-size: 0.95rem;
		text-align: end;
	}
	.add-movement {
		color: var(--color-primary-text);
		font-weight: 600;
	}

	.panel {
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
		padding: var(--space-md);
		border-top: 1px solid var(--color-primary);
		background: var(--color-primary-light);
	}
	.panel :global(.demo-link) {
		align-self: flex-start;
	}
	.panel-foot {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-2xs);
	}
	.text-danger {
		margin-inline-start: auto;
		min-height: var(--tap-target-min);
		padding: 0 var(--space-sm);
		border: none;
		border-radius: var(--radius-md);
		background: none;
		color: var(--color-danger-text);
		font: inherit;
		font-weight: 600;
		cursor: pointer;
	}
	.text-danger:hover {
		background: var(--color-danger-light);
	}

	.kinds {
		display: flex;
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-surface);
		overflow: hidden;
	}
	.editor-form .kinds label {
		position: relative;
		flex: 1 1 auto;
		flex-direction: row;
		align-items: center;
		justify-content: center;
		min-height: var(--tap-target-min);
		padding: 0 var(--space-2xs);
		font-weight: 500;
		cursor: pointer;
	}
	/* Two choices of several words each: equal halves, centred, with room at
	   the edges when they wrap. */
	.editor-form .kinds.sentences label {
		flex: 1 1 0;
		padding: var(--space-xs) var(--space-sm);
		text-align: center;
	}
	.editor-form .kinds label.selected {
		background: var(--color-primary);
		color: var(--color-on-primary);
		font-weight: 700;
	}
	.kinds input {
		position: absolute;
		inset: 0;
		opacity: 0;
		cursor: pointer;
	}
	.kinds label:focus-within {
		outline: 2px solid var(--color-text);
		outline-offset: -4px;
	}

	.editor-form .checkbox {
		flex-direction: row;
		align-items: center;
		gap: var(--space-sm);
		min-height: var(--tap-target-min);
		cursor: pointer;
	}
	.checkbox input {
		width: 1.25rem;
		height: 1.25rem;
	}

	.icon-btn {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		flex: none;
		width: var(--tap-target-min);
		height: var(--tap-target-min);
		border: none;
		border-radius: var(--radius-md);
		background: none;
		color: var(--color-text-secondary);
		cursor: pointer;
	}
	.icon-btn:hover:not(:disabled),
	.icon-btn.active {
		background: var(--color-primary-light);
		color: var(--color-primary-text);
	}
	.icon-btn:disabled {
		opacity: 0.4;
		cursor: default;
	}
	.icon-btn:focus-visible,
	.text-danger:focus-visible {
		outline: 2px solid var(--color-primary);
		outline-offset: 1px;
	}

	.add-block {
		min-height: var(--tap-target-min);
	}

	/* Save stays in reach while a long plan scrolls. In a dialog the bar
	   covers the body's own padding, so nothing shows under it. */
	.foot {
		position: sticky;
		bottom: 0;
		z-index: 2;
		padding: var(--space-sm) 0;
		border-top: 1px solid var(--color-border);
		background: var(--color-bg);
	}
	/* Sticks at the box's edge, past the modal's own padding, so no row shows
	   beneath it. */
	:global(.modal-body) .foot {
		bottom: calc(-1 * var(--modal-pad));
		margin: 0 calc(-1 * var(--modal-pad)) calc(-1 * var(--modal-pad));
		padding: var(--space-sm) var(--modal-pad);
		background: var(--color-surface);
	}
	.foot-row {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: flex-end;
		gap: var(--space-sm);
	}
	.est {
		flex: 1;
		margin: 0;
		color: var(--color-text-secondary);
		font-size: 0.95rem;
	}
	.conflict {
		margin-bottom: var(--space-sm);
	}
	.conflict p {
		margin: var(--space-xs) 0 0;
		color: var(--color-text-secondary);
		font-size: 0.9rem;
	}

	@media (max-width: 560px) {
		.options .pair {
			grid-template-columns: minmax(0, 1fr);
		}
	}
	@media (max-width: 17rem) {
		.kinds,
		.movement-toggle {
			flex-wrap: wrap;
		}
		.movement-name {
			flex-basis: auto;
		}
		.pair {
			grid-template-columns: minmax(0, 1fr);
		}
	}
	/* At large text the bar would cover most of the form it saves. */
	@media (max-width: 17rem), (max-height: 15rem) {
		.foot {
			position: static;
		}
	}
</style>
