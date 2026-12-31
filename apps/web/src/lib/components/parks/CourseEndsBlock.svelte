<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { formatLatLng, type CourseEnds } from '#lib/parks/park_courses.ts';
	import { mapsStartUrl } from '#lib/routes/course_drive.ts';
	import { courseDirections, WALK_DIRECTIONS_LABEL, type CourseWalkIn } from '#lib/parks/walk_in.ts';
	import { formatShortDistance } from '#lib/format/short_distance.ts';
	import { getUnit } from '#lib/format/units.svelte.ts';

	// Getting to a course: the guide's sentence about where to park when it
	// has one, one button for directions to the start, then the start and
	// finish as coordinates to copy, in the open. `ends` comes from
	// `courseEnds`, over the line this page already draws, so it shows nothing
	// the page does not.
	let {
		ends,
		testidPrefix,
		headingLevel = 2,
		gettingThere = null,
		primary = false,
		walkIn = null,
	}: {
		ends: CourseEnds;
		testidPrefix: string;
		headingLevel?: 2 | 3;
		/** The route guide's free-text note, in the guide's own language. */
		gettingThere?: { text: string; lang: string } | null;
		/** Whether the directions button is the page's one filled action. */
		primary?: boolean;
		/** The walk to the start: directions then end where it begins, and one sentence says the rest. */
		walkIn?: CourseWalkIn | null;
	} = $props();

	type Which = 'start' | 'finish' | 'startFinish';
	const KEYS: Record<Which, { label: MessageKey; copy: MessageKey }> = {
		start: { label: 'parks.legendStart', copy: 'parks.endsCopyStart' },
		finish: { label: 'parks.legendFinish', copy: 'parks.endsCopyFinish' },
		startFinish: { label: 'parks.legendStartFinish', copy: 'parks.endsCopyStartFinish' },
	};

	const rows = $derived<{ which: Which; point: { lat: number; lng: number } }[]>(
		ends.finish
			? [
					{ which: 'start', point: ends.start },
					{ which: 'finish', point: ends.finish },
				]
			: [{ which: 'startFinish', point: ends.start }],
	);

	const directions = $derived(courseDirections(ends.start, walkIn));

	let copied = $state<Which | null>(null);
	let failed = $state<Which | null>(null);

	async function copy(which: Which, text: string) {
		copied = null;
		failed = null;
		try {
			await navigator.clipboard.writeText(text);
			copied = which;
		} catch (e) {
			console.error('course ends: copy failed', e);
			failed = which;
		}
	}
</script>

<section class="course-ends" aria-labelledby="{testidPrefix}-ends-title" data-testid="{testidPrefix}-ends">
	<svelte:element this={`h${headingLevel}`} id="{testidPrefix}-ends-title" class="title">
		{m('parks.guide.gettingThere')}
	</svelte:element>
	{#if gettingThere}
		<p class="getting-there" lang={gettingThere.lang} data-testid="{testidPrefix}-ends-getting-there">{gettingThere.text}</p>
	{/if}
	{#if walkIn}
		<p class="getting-there" data-testid="{testidPrefix}-ends-walk-in">
			{m(walkIn.carPark ? 'parks.walkInFromCarPark' : 'parks.walkInFromTrail', {
				distance: formatShortDistance(walkIn.distanceM, getUnit()),
			})}
		</p>
	{/if}
	<a
		class={[
			'btn get-directions',
			{ 'btn-primary': primary, 'btn-outline': !primary, 'btn-sm': !primary },
		]}
		href={mapsStartUrl('google', directions.to)}
		target="_blank"
		rel="noopener noreferrer"
		data-testid="{testidPrefix}-ends-get-directions"
	>
		<span class="material-symbols" aria-hidden="true">directions</span>
		{m(directions.end === 'start' ? 'parks.endsGetDirections' : WALK_DIRECTIONS_LABEL[directions.end])}
	</a>
	<ul>
		{#each rows as { which, point } (which)}
			{const text = $derived(formatLatLng(point))}
			<li data-testid="{testidPrefix}-ends-{which}">
				<span class="label">{m(KEYS[which].label)}</span>
				<code class="coords" data-testid="{testidPrefix}-ends-{which}-coords">{text}</code>
				<span class="actions">
					<button
						type="button"
						class="btn btn-outline btn-sm"
						aria-label={m(KEYS[which].copy)}
						onclick={() => copy(which, text)}
						data-testid="{testidPrefix}-ends-{which}-copy"
					>
						<span class="material-symbols" aria-hidden="true">content_copy</span>
						{m('parks.endsCopy')}
					</button>
					<!-- The start's directions are the button above. -->
					{#if which === 'finish'}
						<a
							class="btn btn-outline btn-sm"
							href={mapsStartUrl('google', point)}
							target="_blank"
							rel="noopener noreferrer"
							aria-label={m('parks.endsDirectionsFinish')}
							data-testid="{testidPrefix}-ends-finish-directions"
						>
							<span class="material-symbols" aria-hidden="true">directions</span>
							{m('parks.endsDirections')}
						</a>
					{/if}
				</span>
				<span class="status" role="status" data-testid="{testidPrefix}-ends-{which}-status">
					{#if copied === which}
						{m('parks.endsCopied')}
					{:else if failed === which}
						<span class="failed">{m('parks.endsCopyFailed')}</span>
					{/if}
				</span>
			</li>
		{/each}
	</ul>
</section>

<style>
	.title {
		margin: 0 0 var(--space-sm);
		font-size: 1rem;
	}
	.getting-there {
		margin: 0 0 var(--space-sm);
		line-height: 1.5;
	}
	.get-directions {
		margin-bottom: var(--space-sm);
	}
	ul {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	li {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-xs) var(--space-sm);
	}
	.label {
		font-weight: 600;
		min-width: 4.5rem;
	}
	.coords {
		font-family: var(--font-mono);
		user-select: all;
	}
	.actions {
		display: inline-flex;
		flex-wrap: wrap;
		gap: var(--space-xs);
	}
	.status {
		flex-basis: 100%;
		color: var(--color-text-secondary);
		font-size: 0.85rem;
	}
	.failed {
		color: var(--color-danger-text);
	}
</style>
