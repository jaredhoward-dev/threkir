<script lang="ts">
	import { loadFailedKey } from '#lib/i18n/error_copy.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import { formatList } from '#lib/i18n/list_format.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import {
		searchPublicEvents,
		type PublicEventResult,
		type PublicEventFilters,
		type EventWeekday,
	} from '#lib/core/data.ts';
	import { fmtCompactDistance } from '#lib/format/units.svelte.ts';
	import { formatPrice } from '#lib/format/format_price.ts';
	import { fromMinorUnits } from '#lib/format/minor_units.ts';
	import FilterBar, { type ActiveFilter, type FilterChip } from './FilterBar.svelte';
	import AppSearchField from './AppSearchField.svelte';
	import UnverifiedTag from './UnverifiedTag.svelte';
	import { eventPath, groupRunWeekdayTime } from '#lib/social/group_run.ts';
	import { formatClubEventStart, formatClubEventTime } from '#lib/explore/club_events.ts';
	import { locateReader } from '#lib/explore/map_browse.ts';

	let query = $state('');
	let category = $state<'' | 'run' | 'cycle' | 'class' | 'social'>('');
	let cadence = $state<'' | 'one_off' | 'weekly' | 'biweekly' | 'monthly'>('');
	let byday = $state<'' | EventWeekday>('');
	let time = $state<'' | 'morning' | 'afternoon' | 'evening'>('');
	let paid = $state<'' | 'free' | 'paid'>('');

	// "Near me / near a place": resolved to a club-location centroid (never the
	// event's revoked precise meet point). `center` is what reaches the RPC;
	// `nearPlace` is the typed text, `nearLabel` the active-filter chip caption.
	let nearPlace = $state('');
	let center = $state<{ lng: number; lat: number } | null>(null);
	let radiusM = $state<number | undefined>(undefined);
	let nearLabel = $state('');
	// Where the reader is reads "Near me" by itself; a place reads "Near Oslo".
	let nearIsMe = $state(false);
	const nearChipLabel = $derived(nearIsMe ? nearLabel : m('nearYou.nearPlace', { place: nearLabel }));
	let geoError = $state('');
	// The place lookup itself failed, so the message offers another go.
	let nearLookupFailed = $state(false);

	let results = $state<PublicEventResult[]>([]);
	let loading = $state(true);
	let error = $state<MessageKey | null>(null);

	const CATEGORIES: { v: '' | 'run' | 'cycle' | 'class' | 'social'; k: MessageKey }[] = [
		{ v: '', k: 'discover.activityAll' },
		{ v: 'run', k: 'eventEditor.catRun' },
		{ v: 'cycle', k: 'eventEditor.catCycle' },
		{ v: 'class', k: 'eventEditor.catClass' },
		{ v: 'social', k: 'eventEditor.catSocial' },
	];

	const WEEKDAYS: EventWeekday[] = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
	const WEEKDAY_KEY: Record<EventWeekday, MessageKey> = {
		MO: 'discover.dayMon',
		TU: 'discover.dayTue',
		WE: 'discover.dayWed',
		TH: 'discover.dayThu',
		FR: 'discover.dayFri',
		SA: 'discover.daySat',
		SU: 'discover.daySun',
	};

	const CADENCE_KEY: Record<Exclude<typeof cadence, ''>, MessageKey> = {
		one_off: 'discover.oneOff',
		weekly: 'discover.weekly',
		biweekly: 'discover.biweekly',
		monthly: 'discover.monthly',
	};
	const TIME_KEY: Record<Exclude<typeof time, ''>, MessageKey> = {
		morning: 'discover.morning',
		afternoon: 'discover.afternoon',
		evening: 'discover.evening',
	};

	let filtersOpen = $state(false);

	const categoryChips = $derived<FilterChip[]>(
		CATEGORIES.map((c) => ({
			key: c.v || 'all',
			label: m(c.k),
			pressed: category === c.v,
			onclick: () => (category = c.v),
			testid: `discover-cat-${c.v || 'all'}`,
		})),
	);

	// The sheet's filters that are on, as removable chips on the bar's line.
	const activeFilters = $derived.by<ActiveFilter[]>(() => {
		const out: ActiveFilter[] = [];
		if (nearLabel) {
			out.push({
				key: 'near',
				label: nearChipLabel,
				onRemove: clearNear,
				testid: 'discover-near-clear',
			});
		}
		if (cadence) {
			out.push({ key: 'cadence-filter', label: m(CADENCE_KEY[cadence]), onRemove: () => (cadence = ''), testid: 'discover-chip-cadence' });
		}
		if (byday) {
			out.push({ key: 'day', label: m(WEEKDAY_KEY[byday]), onRemove: () => (byday = ''), testid: 'discover-chip-day' });
		}
		if (time) {
			out.push({ key: 'time', label: m(TIME_KEY[time]), onRemove: () => (time = ''), testid: 'discover-chip-time' });
		}
		if (paid) {
			out.push({
				key: 'price',
				label: m(paid === 'free' ? 'discover.free' : 'discover.paid'),
				onRemove: () => (paid = ''),
				testid: 'discover-chip-price',
			});
		}
		return out;
	});

	// Only the latest search's answer is shown: an earlier one can answer last.
	let runSeq = 0;
	// Searches still out, the dropped ones included, so a test can tell when a
	// late answer has been handled rather than sleeping on it.
	let runsOut = $state(0);

	async function run() {
		const seq = ++runSeq;
		runsOut++;
		loading = true;
		error = null;
		const f: PublicEventFilters = {};
		if (query.trim()) f.query = query.trim();
		if (category) f.category = category;
		if (cadence) f.cadence = cadence;
		if (byday) f.byday = byday;
		if (time) f.time = time;
		if (paid) f.paid = paid;
		if (center) {
			f.center = center;
			if (radiusM != null) f.radiusM = radiusM;
		}
		try {
			const rows = await searchPublicEvents(f);
			if (seq === runSeq) results = rows;
		} catch (e) {
			if (seq === runSeq) error = loadFailedKey(e, 'discover.searchFailed');
		} finally {
			if (seq === runSeq) loading = false;
			runsOut--;
		}
	}

	// Debounced reactive search — reading the filter signals registers them as
	// deps, so any change reschedules the query; the initial run fires on mount.
	let timer: ReturnType<typeof setTimeout> | undefined;
	$effect(() => {
		query;
		category;
		cadence;
		byday;
		paid;
		time;
		center;
		radiusM;
		clearTimeout(timer);
		timer = setTimeout(run, 250);
		return () => clearTimeout(timer);
	});

	// Geocode the typed place on its own debounce (mirrors searchClubs): a
	// resolved centroid sets `center`, which the search effect above picks up.
	// Driven by oninput, not a reactive effect, so the geolocation path can set
	// `center` without an empty `nearPlace` clobbering it.
	let placeTimer: ReturnType<typeof setTimeout> | undefined;
	function onNearPlaceInput(value: string) {
		nearPlace = value;
		dropFix();
		geoError = '';
		nearLookupFailed = false;
		clearTimeout(placeTimer);
		const term = nearPlace.trim();
		if (!term) {
			center = null;
			radiusM = undefined;
			nearLabel = '';
			return;
		}
		placeTimer = setTimeout(() => void lookUpNearPlace(term), 350);
	}

	async function lookUpNearPlace(term: string) {
		const { geocodePlace } = await import('#lib/routes/geocoding.ts');
		const outcome = await geocodePlace(term);
		if (outcome.status === 'aborted' || term !== nearPlace.trim()) return;
		const place = outcome.status === 'ok' ? outcome.place : null;
		if (place) {
			center = place.center;
			radiusM = place.radiusM;
			nearLabel = term;
			nearIsMe = false;
			geoError = '';
			return;
		}
		center = null;
		radiusM = undefined;
		nearLabel = '';
		nearLookupFailed = outcome.status === 'unavailable';
		geoError =
			outcome.status === 'unavailable'
				? m('discover.nearUnavailable')
				: outcome.status === 'ok'
					? m('discover.nearNoMatch')
					: '';
	}

	async function retryNearPlace() {
		clearTimeout(placeTimer);
		const term = nearPlace.trim();
		if (!term) return;
		nearLookupFailed = false;
		geoError = '';
		await lookUpNearPlace(term);
	}

	// A fix can take up to the 10 s timeout; until it answers the button is
	// busy, so a second tap neither starts another request nor looks ignored.
	let locating = $state(false);
	// The position asked for last: one that answers after a place was chosen or
	// the filter cleared sets nothing.
	let locateSeq = 0;
	function dropFix() {
		locateSeq += 1;
		locating = false;
	}

	async function useMyLocation() {
		if (locating) return;
		const seq = ++locateSeq;
		geoError = '';
		nearLookupFailed = false;
		locating = true;
		const found = await locateReader(navigator);
		if (seq !== locateSeq) return;
		locating = false;
		if (!found.at) {
			geoError = m(found.note);
			return;
		}
		clearTimeout(placeTimer);
		center = found.at;
		radiusM = undefined;
		nearPlace = '';
		nearLabel = m('discover.nearMe');
		nearIsMe = true;
		geoError = '';
	}

	function clearNear() {
		clearTimeout(placeTimer);
		dropFix();
		nearPlace = '';
		center = null;
		radiusM = undefined;
		nearLabel = '';
		geoError = '';
	}

	function distanceLabel(r: PublicEventResult): string | null {
		if (r.distance_m == null) return null;
		return m('discover.distanceAway', { distance: fmtCompactDistance(r.distance_m) });
	}

	function categoryLabel(c: string): string {
		const hit = CATEGORIES.find((x) => x.v === c);
		return hit ? m(hit.k) : c;
	}

	function priceLabel(r: PublicEventResult): string {
		if (r.price_cents == null) return m('discover.free');
		const currency = (r.currency ?? 'usd').toUpperCase();
		return formatPrice(fromMinorUnits(r.price_cents, currency), { currency });
	}

	/**
	 * "Sat, Dec 19, 8:00 AM" for a one-off, "Weekly · Sat · 8:00 AM" for a
	 * series, on the event's own clock. A series names no date:
	 * `search_public_events` returns neither its end nor the occurrences called
	 * off, and `starts_at` is the first one ever. Twin of the phone's
	 * `_whenLabel` in `discover_screen.dart`.
	 */
	function whenLabel(r: PublicEventResult): string {
		const start = { next: new Date(r.starts_at), timezone: r.timezone };
		if (!r.recurrence_freq) return formatClubEventStart(start, activeFormatLocale());
		return `${cadenceLabel(r)} · ${formatClubEventTime(start, activeFormatLocale())}`;
	}

	function cadenceLabel(r: PublicEventResult): string {
		const freq =
			r.recurrence_freq === 'weekly'
				? m('discover.weekly')
				: r.recurrence_freq === 'biweekly'
					? m('discover.biweekly')
					: m('discover.monthly');
		const byday = r.recurrence_byday ?? [];
		const days = formatList(
			(byday.length === 0 && r.recurrence_freq !== 'monthly' ? [groupRunWeekdayTime(r.starts_at, r.timezone).weekday] : byday).map((d) => m(WEEKDAY_KEY[d as EventWeekday] ?? 'discover.dayMon')),
			'plain',
		);
		return days ? `${freq} · ${days}` : freq;
	}
</script>

{#snippet nearError(testid?: string)}
	<p class="near-error" data-testid={testid}>
		<span>{geoError}</span>
		{#if nearLookupFailed}
			<button type="button" class="btn btn-secondary btn-sm" onclick={handsFocus(retryNearPlace, ['[data-testid="discover-near-retry"]', '[data-testid="discover-near"]', '[data-testid="discover-near-clear"]'])} data-testid="discover-near-retry">
				{m('placeSearch.retry')}
			</button>
		{/if}
	</p>
{/snippet}

{#snippet discoverSearch()}
	<AppSearchField bind:value={query} label={m('discover.searchPlaceholder')} testid="discover-search" />
{/snippet}

{#snippet discoverFilters()}
	<section class="sheet-field" aria-labelledby="discover-near-heading">
		<h3 id="discover-near-heading">{m('discover.nearLabel')}</h3>
		<div class="near-row">
			<AppSearchField
				value={nearPlace}
				oninput={onNearPlaceInput}
				label={m('discover.nearLabel')}
				placeholder={m('discover.nearPlaceholder')}
				testid="discover-near"
			/>
			<button type="button" class="chip near-locate" onclick={useMyLocation} aria-disabled={locating} aria-busy={locating} data-testid="discover-use-location">
				{m('discover.useMyLocation')}
			</button>
		</div>
		<div class="live-region" role="status">
			{#if geoError}
				{@render nearError('discover-near-error')}
			{/if}
		</div>
	</section>

	<div class="select-row">
		<label class="field">
			<span>{m('discover.cadenceLabel')}</span>
			<select bind:value={cadence} data-testid="discover-cadence">
				<option value="">{m('discover.cadenceAny')}</option>
				<option value="one_off">{m('discover.oneOff')}</option>
				<option value="weekly">{m('discover.weekly')}</option>
				<option value="biweekly">{m('discover.biweekly')}</option>
				<option value="monthly">{m('discover.monthly')}</option>
			</select>
		</label>
		<label class="field">
			<span>{m('discover.dayLabel')}</span>
			<select bind:value={byday} data-testid="discover-day">
				<option value="">{m('discover.dayAny')}</option>
				{#each WEEKDAYS as d (d)}
					<option value={d}>{m(WEEKDAY_KEY[d])}</option>
				{/each}
			</select>
		</label>
		<label class="field">
			<span>{m('discover.timeLabel')}</span>
			<select bind:value={time} data-testid="discover-time">
				<option value="">{m('discover.timeAny')}</option>
				<option value="morning">{m('discover.morning')}</option>
				<option value="afternoon">{m('discover.afternoon')}</option>
				<option value="evening">{m('discover.evening')}</option>
			</select>
		</label>
	</div>

	<section class="sheet-field" aria-labelledby="discover-price-heading">
		<h3 id="discover-price-heading">{m('discover.priceLabel')}</h3>
		<div class="chip-row" role="group" aria-labelledby="discover-price-heading">
			<button
				type="button"
				class={['chip', { active: paid === '' }]}
				aria-pressed={paid === ''}
				onclick={() => (paid = '')}
				data-testid="discover-price-any">{m('discover.priceAny')}</button
			>
			<button
				type="button"
				class={['chip', { active: paid === 'free' }]}
				aria-pressed={paid === 'free'}
				onclick={() => (paid = 'free')}
				data-testid="discover-price-free">{m('discover.free')}</button
			>
			<button
				type="button"
				class={['chip', { active: paid === 'paid' }]}
				aria-pressed={paid === 'paid'}
				onclick={() => (paid = 'paid')}
				data-testid="discover-price-paid">{m('discover.paid')}</button
			>
		</div>
	</section>
{/snippet}

<div class="discover" data-testid="discover" data-reads-out={runsOut}>
	<!-- Search and the category chips on the bar; place, cadence, day, time
	     and price in the Filters sheet (conventions.md § Web lists). -->
	<div class="discover-filter-bar">
		<FilterBar
			idPrefix="discover"
			search={discoverSearch}
			chips={categoryChips}
			chipsLabel={m('eventEditor.category')}
			{activeFilters}
			filters={discoverFilters}
			activeFilterCount={activeFilters.length}
			bind:filtersOpen
		/>
		<div class="live-region" role="status">
			{#if geoError && !filtersOpen}
				{@render nearError()}
			{/if}
		</div>
	</div>

	{#if loading}
		<p class="state-msg">{m('discover.loading')}</p>
	{:else if error}
		<div class="discover-error" role="alert" data-testid="discover-error">
			<span class="material-symbols" aria-hidden="true">error</span>
			<span>{m(error)}</span>
			<button type="button" class="btn btn-outline" onclick={handsFocus(run, ['[data-testid="discover-retry"]', '[data-testid="discover-results"]', '#main-content h1'])} data-testid="discover-retry">
				{m('discover.retry')}
			</button>
		</div>
	{:else if results.length === 0}
		<p class="state-msg" data-testid="discover-empty">{m('discover.empty')}</p>
	{:else}
		<ul class="results" data-testid="discover-results">
			{#each results as r (r.id)}
				<li>
					<a class="card-elevated result" href={eventPath(r.id, { slug: r.club_slug, hostRun: r.host_run })}>
						<div class="result-main">
							<strong class="result-title">{r.title}</strong>
							{#if r.host_run}
								<span class="result-club result-host" data-testid="discover-host-run">
									<span class="result-host-name">{m('groupRun.hostedBy', { name: r.club_name })}</span>
									<UnverifiedTag />
								</span>
							{:else}
								<span class="result-club">{r.club_name}</span>
							{/if}
							{#if r.park_course}
								<span class="result-course" data-testid="discover-course"
									>{m('eventCourse.page.runs', { course: r.park_course.name })}</span
								>
							{/if}
							<span class="result-meta">
								<span data-testid="discover-when">{whenLabel(r)}</span> · {categoryLabel(r.category)}
								{#if r.discipline}· {r.discipline}{/if}
								{#if distanceLabel(r)}
									· <span class="result-distance" data-testid="discover-distance"
										>{distanceLabel(r)}</span
									>
								{/if}
							</span>
						</div>
						<span class={['price-chip', { free: r.price_cents == null }]}>{priceLabel(r)}</span>
					</a>
				</li>
			{/each}
		</ul>
	{/if}
</div>

<style>
	.discover {
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
	}
	.discover-filter-bar {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	.sheet-field {
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
	}
	.sheet-field h3 {
		margin: 0;
		font-size: var(--font-size-section-title);
		font-weight: 600;
	}
	.near-row {
		display: flex;
		gap: 0.4rem;
		align-items: stretch;
	}
	.near-locate {
		flex-shrink: 0;
		white-space: nowrap;
	}
	.near-error {
		color: var(--color-danger-text);
		font-size: 0.85rem;
		margin: 0;
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		gap: var(--space-sm);
	}
	.result-distance {
		font-weight: 600;
		color: var(--color-text);
	}
	.chip-row {
		display: flex;
		flex-wrap: wrap;
		gap: 0.4rem;
	}
	.chip {
		appearance: none;
		border: 1.5px solid var(--color-border);
		background: var(--color-surface);
		color: var(--color-text-secondary);
		padding: 0.35rem 0.8rem;
		border-radius: 999px;
		font-size: 0.85rem;
		font-weight: 600;
		cursor: pointer;
	}
	.chip:hover {
		color: var(--color-text);
	}
	.chip.active {
		background: var(--color-primary);
		border-color: var(--color-primary);
		color: var(--color-on-primary);
	}
	.select-row {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-md);
		align-items: flex-start;
	}
	.field {
		display: flex;
		flex-direction: column;
		gap: 0.3rem;
	}
	.field > span {
		font-size: 0.8rem;
		font-weight: 600;
		color: var(--color-text-secondary);
	}
	.field select {
		padding: 0.45rem 0.75rem;
		border: 1.5px solid var(--color-border);
		border-radius: var(--radius-md);
		background: var(--color-surface);
		color: var(--color-text);
		font-size: 0.9rem;
	}
	.state-msg {
		color: var(--color-text-secondary);
		padding: var(--space-lg) 0;
	}
	.discover-error {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		padding: var(--space-md) 0;
		color: var(--color-danger-text);
	}
	.discover-error span:not(.material-symbols) {
		flex: 1 1 auto;
	}
	.discover-error .material-symbols {
		flex-shrink: 0;
	}
	.discover-error .btn {
		flex-shrink: 0;
	}
	.results {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	.result {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-md);
		padding: var(--space-md);
		text-decoration: none;
		color: inherit;
	}
	.result-main {
		display: flex;
		flex-direction: column;
		gap: 0.15rem;
		min-width: 0;
	}
	.result-title {
		font-size: 1rem;
		font-weight: 700;
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.result-club {
		font-size: 0.9rem;
		color: var(--color-text);
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.result-host {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
	}
	.result-host-name {
		overflow: hidden;
		text-overflow: ellipsis;
	}
	.result-course {
		font-size: 0.85rem;
		color: var(--color-text);
		overflow: hidden;
		text-overflow: ellipsis;
		white-space: nowrap;
	}
	.result-meta {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
	.price-chip {
		flex-shrink: 0;
		padding: 0.3rem 0.7rem;
		border-radius: 999px;
		font-size: 0.85rem;
		font-weight: 700;
		background: var(--color-primary-light);
		color: var(--color-primary-text);
	}
	.price-chip.free {
		background: color-mix(in srgb, var(--color-text) 8%, transparent);
		color: var(--color-text-secondary);
	}
</style>
