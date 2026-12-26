<script lang="ts">
	// The event editor's optional "Runs a park course" field (issue #1627,
	// decisions § 3023). It links the course; nothing of the course is copied
	// onto the event, so a distance left empty is read from the course by the
	// server. Picking one shows the host the course's group-permit line.
	import { onMount } from 'svelte';
	import AppSearchField from '#lib/components/AppSearchField.svelte';
	import { supabase } from '#lib/core/supabase.ts';
	import { formatDistance } from '#lib/format/units.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import {
		parkCourseIsPickable,
		parkCourseSearchTerm,
		type ParkCourseOption
	} from '#lib/social/event_park_course_picker.ts';
	import {
		fetchParkCourseOption,
		searchParkCoursesForEvent
	} from '#lib/social/event_park_course_read.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	let {
		courseId = $bindable(''),
		refusal = $bindable(null)
	}: {
		courseId: string;
		/** The server's refusal of the picked course, already translated; cleared when the pick changes. */
		refusal?: string | null;
	} = $props();

	const SEARCH_DELAY_MS = 250;

	let chosen = $state<ParkCourseOption | null>(null);
	let chosenUnreadable = $state(false);
	let query = $state('');
	let results = $state<ParkCourseOption[]>([]);
	let phase = $state<'idle' | 'searching' | 'done' | 'failed'>('idle');
	let timer: ReturnType<typeof setTimeout> | null = null;
	let searchSeq = 0;

	onMount(() => {
		if (courseId) void loadChosen(courseId);
		return () => {
			if (timer) clearTimeout(timer);
		};
	});

	async function loadChosen(id: string) {
		try {
			const option = await fetchParkCourseOption(supabase, id);
			if (courseId !== id) return;
			chosen = option;
			chosenUnreadable = option === null;
		} catch (e) {
			console.error('fetchParkCourseOption failed', e);
			if (courseId === id) chosenUnreadable = true;
		}
	}

	function onQueryInput() {
		if (timer) clearTimeout(timer);
		const seq = ++searchSeq;
		if (!parkCourseSearchTerm(query)) {
			results = [];
			phase = 'idle';
			return;
		}
		phase = 'searching';
		timer = setTimeout(() => void runSearch(query, seq), SEARCH_DELAY_MS);
	}

	async function runSearch(q: string, seq: number) {
		try {
			const found = await searchParkCoursesForEvent(supabase, q);
			if (seq !== searchSeq) return;
			results = found;
			phase = 'done';
		} catch (e) {
			console.error('searchParkCoursesForEvent failed', e);
			if (seq !== searchSeq) return;
			results = [];
			phase = 'failed';
		}
	}

	function pick(option: ParkCourseOption) {
		searchSeq++;
		chosen = option;
		chosenUnreadable = false;
		refusal = null;
		courseId = option.id;
		query = '';
		results = [];
		phase = 'idle';
	}

	function clear() {
		chosen = null;
		chosenUnreadable = false;
		refusal = null;
		courseId = '';
	}
</script>

<div class="field" data-testid="event-park-course-field">
	{#if courseId}
		<span class="label">
			{m('eventCourse.picker.label')} <span class="optional">{m('eventEditor.optional')}</span>
		</span>
		<div class="chosen" data-testid="event-park-course-chosen">
			<span class="chosen-text">
				{#if chosen}
					<span class="chosen-name">{chosen.name}</span>
					<span class="chosen-park">{chosen.parkName} · {formatDistance(chosen.distanceM)}</span>
				{:else if chosenUnreadable}
					<span class="chosen-park">{m('eventCourse.picker.linkedUnreadable')}</span>
				{:else}
					<span class="chosen-park">{m('eventCourse.picker.loading')}</span>
				{/if}
			</span>
			<button class="btn-secondary btn-sm" type="button" onclick={handsFocus(clear, '[data-testid="event-park-course-search"]')} data-testid="event-park-course-clear">
				{m('eventCourse.picker.clear')}
			</button>
		</div>
		{#if refusal}
			<p class="refusal" role="alert" data-testid="event-park-course-refusal">{refusal}</p>
		{/if}
		{#if chosen && !parkCourseIsPickable(chosen)}
			<p class="closed" data-testid="event-park-course-closed">{m('eventCourse.picker.closedNow')}</p>
		{/if}
		<p class="permit" data-testid="event-park-course-permit">
			<span class="material-symbols" aria-hidden="true">health_and_safety</span>
			<span>{m('parks.groupPermitNotice')}</span>
		</p>
		{#if chosen}
			<span class="hint" data-testid="event-park-course-distance-hint">
				{m('eventCourse.picker.distanceHint', { distance: formatDistance(chosen.distanceM) })}
			</span>
		{/if}
	{:else}
		<span class="label">
			{m('eventCourse.picker.label')} <span class="optional">{m('eventEditor.optional')}</span>
		</span>
		<AppSearchField
			bind:value={query}
			oninput={onQueryInput}
			label={m('eventCourse.picker.label')}
			placeholder={m('eventCourse.picker.searchPlaceholder')}
			describedby="event-park-course-hint"
			testid="event-park-course-search"
		/>
		<span class="hint" id="event-park-course-hint">
			{m('eventCourse.picker.hint')}
		</span>
		<div aria-live="polite">
			{#if phase === 'searching'}
				<p class="status">{m('eventCourse.picker.searching')}</p>
			{:else if phase === 'failed'}
				<p class="status failed" role="alert" data-testid="event-park-course-search-failed">
					{m('eventCourse.picker.searchFailed')}
				</p>
			{:else if phase === 'done' && results.length === 0}
				<p class="status" data-testid="event-park-course-empty">{m('eventCourse.picker.noMatches')}</p>
			{/if}
		</div>
		{#if results.length > 0}
			<ul class="results" data-testid="event-park-course-results">
				{#each results as option (option.id)}
					<li>
						<button type="button" class="result" onclick={() => pick(option)} data-testid="event-park-course-option">
							<span class="chosen-name">{option.name}</span>
							<span class="chosen-park">{option.parkName} · {formatDistance(option.distanceM)}</span>
						</button>
					</li>
				{/each}
			</ul>
		{/if}
	{/if}
</div>

<style>
	.label {
		font-size: 0.9rem;
		font-weight: 600;
	}
	.chosen {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-sm);
		padding: var(--space-sm);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-surface);
	}
	.chosen-text,
	.result {
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
		min-width: 0;
		text-align: start;
	}
	.chosen-name {
		font-weight: 600;
		overflow-wrap: anywhere;
	}
	.chosen-park {
		color: var(--color-text-secondary);
		font-size: 0.85rem;
		overflow-wrap: anywhere;
	}
	.permit {
		display: flex;
		align-items: flex-start;
		gap: var(--space-xs);
		margin: 0;
		padding: var(--space-sm);
		border: 1px solid var(--color-border);
		border-inline-start: 4px solid var(--color-warning);
		border-radius: var(--radius-md);
		background: var(--color-surface);
		font-size: 0.9rem;
		line-height: 1.45;
	}
	.permit .material-symbols {
		font-size: 1.2rem;
		color: var(--color-warning-text);
	}
	.refusal,
	.status.failed {
		color: var(--color-danger-text);
	}
	.closed {
		margin: 0;
		font-size: 0.85rem;
		font-weight: 600;
		color: var(--color-warning-text);
	}
	.refusal,
	.status {
		margin: 0;
		font-size: 0.85rem;
	}
	.status {
		color: var(--color-text-secondary);
	}
	.results {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
	}
	.result {
		width: 100%;
		min-height: 44px;
		padding: var(--space-sm);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-surface);
		color: var(--color-text);
		cursor: pointer;
	}
	.result:hover,
	.result:focus-visible {
		border-color: var(--color-primary);
	}
</style>
