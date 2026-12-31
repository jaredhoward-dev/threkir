<script lang="ts">
	import { charLimit } from '#lib/util/char_limit.svelte.ts';
	import { onMount, untrack } from 'svelte';
	import EventParkCoursePicker from '#lib/components/EventParkCoursePicker.svelte';
	import MapPointPicker from '#lib/components/MapPointPicker.svelte';
	import UnsavedChangesGuard from '#lib/components/UnsavedChangesGuard.svelte';
	import { postGroupRun, updateGroupRun } from '#lib/core/data.ts';
	import { trackDirty } from '#lib/core/form_dirty.ts';
	import { getUnit } from '#lib/format/units.svelte.ts';
	import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { MIN_PLACE_QUERY_LENGTH } from '#lib/routes/geocoding_math.ts';
	import { EXPLORE_MAP_VIEW_KEY, loadMapView, quietFix } from '#lib/routes/map_view_memory.ts';
	import {
		GROUP_RUN_CADENCES,
		GROUP_RUN_LIMIT,
		GROUP_RUN_PLACE_MAX,
		GROUP_RUN_TITLE_MAX,
		groupRunDistanceMetres,
		groupRunFieldsFrom,
		groupRunPaceSecPerKm,
		groupRunProblems,
		groupRunRefusalKey,
		groupRunWeekdayTime,
		nextGroupRunStart,
		type GroupRunCadence,
		type GroupRunDraft,
		type GroupRunProblem,
	} from '#lib/social/group_run.ts';
	import { WEEKDAY_CODES } from '#lib/social/recurrence.ts';
	import { isKnownTimeZone } from '#lib/social/zoned_time.ts';
	import { isParkCourseNotLiveError } from '#lib/social/event_park_course_picker.ts';
	import type { Weekday } from '#lib/types.ts';

	// The one form behind "Post a group run" and the host's Edit (issue #1623,
	// docs/features/clubless_group_runs.md § What the runner sees). Posting
	// asks for the public-place tick and the cadence; an edit changes the
	// name, day and time, meeting point and distance or pace of a run already
	// posted, through the ordinary event update the host may make.

	interface Existing {
		id: string;
		title: string;
		starts_at: string;
		timezone: string | null;
		recurrence_freq: string | null;
		meet_label: string | null;
		meetPoint: { lat: number; lng: number } | null;
		distance_m: number | null;
		pace_target_sec: number | null;
		park_course_id: string | null;
	}

	let {
		existing,
		onposted,
		onsaved,
		oncancel,
	}: {
		existing?: Existing;
		onposted?: (eventId: string) => void;
		onsaved?: () => void;
		oncancel?: () => void;
	} = $props();

	const unit: 'km' | 'mi' = getUnit() === 'mi' ? 'mi' : 'km';
	const zone = untrack(() => existing?.timezone) ?? localZone();
	const start = untrack(() => (existing ? groupRunWeekdayTime(existing.starts_at, zone) : null));
	const initial = untrack(() => groupRunFieldsFrom(existing?.distance_m, existing?.pace_target_sec, unit));

	let title = $state(untrack(() => existing?.title ?? ''));
	let weekday = $state<Weekday | ''>(start?.weekday ?? '');
	let time = $state(start?.time ?? '');
	let cadence = $state<GroupRunCadence>('weekly');
	let place = $state(untrack(() => existing?.meet_label ?? ''));
	let lat = $state<number | null>(untrack(() => existing?.meetPoint?.lat ?? null));
	let lng = $state<number | null>(untrack(() => existing?.meetPoint?.lng ?? null));
	let distance = $state<number | string | null>(initial.distance);
	let paceMin = $state<number | string | null>(initial.paceMin);
	let paceSec = $state<number | string | null>(initial.paceSec);
	let ack = $state(false);
	let parkCourseId = $state<string>(untrack(() => existing?.park_course_id ?? ''));
	let parkCourseRefusal = $state<string | null>(null);

	let mapCenter = $state<{ lat: number; lng: number } | null>(null);
	let finding = $state(false);
	let findError = $state<string | null>(null);
	let busy = $state(false);
	let error = $state<string | null>(null);
	let shown = $state<GroupRunProblem[]>([]);

	const draft = $derived<GroupRunDraft>({
		title,
		weekday,
		time,
		cadence,
		place,
		lat,
		lng,
		distance,
		paceMin,
		paceSec,
		ack,
	});
	const problems = $derived(groupRunProblems(draft, unit, { needAck: !existing }));
	const agreed = $derived(existing != null || ack);

	const dirty = trackDirty(() => ({
		title,
		weekday,
		time,
		cadence,
		place,
		lat,
		lng,
		distance,
		paceMin,
		paceSec,
		ack,
		parkCourseId,
	}));

	const PROBLEM_COPY: Record<GroupRunProblem, MessageKey> = {
		title: 'groupRun.problemTitle',
		weekday: 'groupRun.problemWeekday',
		time: 'groupRun.problemTime',
		place: 'groupRun.problemPlace',
		point: 'groupRun.problemPin',
		distance: 'groupRun.problemDistance',
		pace: 'groupRun.problemPace',
		ack: 'groupRun.errorAck',
	};
	const CADENCE_COPY: Record<GroupRunCadence, MessageKey> = {
		weekly: 'groupRun.cadenceWeekly',
		biweekly: 'groupRun.cadenceBiweekly',
		once: 'groupRun.cadenceOnce',
	};

	function localZone(): string {
		try {
			const tz = Intl.DateTimeFormat().resolvedOptions().timeZone;
			return isKnownTimeZone(tz) ? tz : 'UTC';
		} catch {
			return 'UTC';
		}
	}

	/// "Monday" in the reader's language. 2024-01-01 was a Monday.
	function weekdayName(code: Weekday): string {
		const day = new Date(Date.UTC(2024, 0, 1 + WEEKDAY_CODES.indexOf(code), 12));
		return new Intl.DateTimeFormat(currentLocale(), { weekday: 'long', timeZone: 'UTC' }).format(day);
	}

	function show(p: GroupRunProblem): boolean {
		return shown.includes(p) && problems.includes(p);
	}

	onMount(() => {
		if (lat != null) return;
		const kept = loadMapView(EXPLORE_MAP_VIEW_KEY);
		if (kept) mapCenter = { lat: kept.lat, lng: kept.lng };
		void quietFix()
			.then((at) => {
				if (at && lat == null) mapCenter = at;
			})
			.catch((e) => console.warn('[group-run] quiet fix failed', e));
	});

	async function findPlace() {
		const term = place.trim();
		if (term.length < MIN_PLACE_QUERY_LENGTH || finding) return;
		finding = true;
		findError = null;
		try {
			const { geocodePlace } = await import('#lib/routes/geocoding.ts');
			const outcome = await geocodePlace(term, undefined, mapCenter ? { proximity: mapCenter } : undefined);
			const hit = outcome.status === 'ok' ? outcome.place : null;
			if (hit) {
				lat = hit.center.lat;
				lng = hit.center.lng;
			} else if (outcome.status === 'ok') {
				findError = m('groupRun.placeNotFound');
			} else if (outcome.status === 'unavailable') {
				findError = m('groupRun.placeUnavailable');
			}
		} catch (e) {
			console.warn('[group-run] place lookup failed', e);
			findError = m('groupRun.placeUnavailable');
		} finally {
			finding = false;
		}
	}

	async function submit(e: SubmitEvent) {
		e.preventDefault();
		if (busy || !agreed) return;
		shown = problems;
		if (problems.length > 0 || lat == null || lng == null || weekday === '') return;
		busy = true;
		error = null;
		parkCourseRefusal = null;
		const chosenCourse = parkCourseId || null;
		const distanceM = groupRunDistanceMetres(distance, unit);
		const paceSecPerKm = groupRunPaceSecPerKm(paceMin, paceSec, unit);
		try {
			if (existing) {
				const before = groupRunWeekdayTime(existing.starts_at, zone);
				const moved =
					before.weekday === weekday && before.time === time
						? null
						: {
								startsAt: nextGroupRunStart(weekday, time, zone).toISOString(),
								weekday,
								recurring: existing.recurrence_freq != null,
							};
				await updateGroupRun(existing.id, {
					title,
					place,
					lat,
					lng,
					distanceM,
					paceSecPerKm,
					parkCourseId: chosenCourse,
					moved,
				});
				dirty.rebaseline();
				onsaved?.();
			} else {
				const id = await postGroupRun({
					title,
					weekday,
					time,
					cadence,
					timezone: zone,
					place,
					lat,
					lng,
					publicPlaceAck: ack,
					distanceM,
					paceSecPerKm,
					parkCourseId: chosenCourse,
				});
				dirty.rebaseline();
				onposted?.(id);
			}
		} catch (err) {
			if (isParkCourseNotLiveError(err)) {
				parkCourseRefusal = m('eventCourse.picker.notLive');
				error = m('eventCourse.picker.notLiveSummary');
				return;
			}
			const key = groupRunRefusalKey(err);
			const fallback: MessageKey = existing ? 'groupRun.saveFailed' : 'groupRun.postFailed';
			error = key ? m(key, { n: GROUP_RUN_LIMIT }) : errorCopy(err, m, 'group-run-form: submit', fallback);
		} finally {
			busy = false;
		}
	}
</script>

<UnsavedChangesGuard isDirty={dirty.isDirty} isBusy={() => busy} />

<form class="editor-form group-run-form" onsubmit={submit} novalidate data-testid="group-run-form">
	<label>
		<span>{m('groupRun.nameLabel')}</span>
		<input
			type="text"
			bind:value={title}
			{@attach charLimit(GROUP_RUN_TITLE_MAX, () => title)}
			placeholder={m('groupRun.namePlaceholder')}
			aria-invalid={show('title')}
			data-testid="group-run-title"
		/>
		{#if show('title')}<span class="field-error" role="alert">{m(PROBLEM_COPY.title)}</span>{/if}
	</label>

	<div class="when">
		<label>
			<span>{m('groupRun.dayLabel')}</span>
			<select bind:value={weekday} aria-invalid={show('weekday')} data-testid="group-run-weekday">
				<option value="" disabled>{m('groupRun.dayPlaceholder')}</option>
				{#each WEEKDAY_CODES as code (code)}
					<option value={code}>{weekdayName(code)}</option>
				{/each}
			</select>
			{#if show('weekday')}<span class="field-error" role="alert">{m(PROBLEM_COPY.weekday)}</span>{/if}
		</label>
		<label>
			<span>{m('groupRun.timeLabel')}</span>
			<input type="time" bind:value={time} aria-invalid={show('time')} data-testid="group-run-time" />
			{#if show('time')}<span class="field-error" role="alert">{m(PROBLEM_COPY.time)}</span>{/if}
		</label>
	</div>

	{#if !existing}
		<fieldset class="cadence" data-testid="group-run-cadence">
			<legend>{m('groupRun.cadenceLabel')}</legend>
			{#each GROUP_RUN_CADENCES as c (c)}
				<label class="radio">
					<input type="radio" name="group-run-cadence" value={c} bind:group={cadence} data-testid="group-run-cadence-{c}" />
					<span>{m(CADENCE_COPY[c])}</span>
				</label>
			{/each}
		</fieldset>
	{/if}

	<div class="effort">
		<label>
			<span>{m('groupRun.distanceLabel', { unit })} <span class="optional">{m('eventEditor.optional')}</span></span>
			<input
				type="text"
				inputmode="decimal"
				bind:value={distance}
				aria-invalid={show('distance')}
				aria-describedby="group-run-effort-hint"
				data-testid="group-run-distance"
			/>
		</label>
		<div class="field">
			<span class="field-label">{m('groupRun.paceLabel', { unit })} <span class="optional">{m('eventEditor.optional')}</span></span>
			<div class="pace">
				<input
					type="text"
					inputmode="numeric"
					bind:value={paceMin}
					aria-label={m('groupRun.paceMinutes')}
					aria-invalid={show('pace')}
					data-testid="group-run-pace-min"
				/>
				<span aria-hidden="true">:</span>
				<input
					type="text"
					inputmode="numeric"
					bind:value={paceSec}
					aria-label={m('groupRun.paceSeconds')}
					aria-invalid={show('pace')}
					data-testid="group-run-pace-sec"
				/>
			</div>
		</div>
	</div>
	<span class="hint" id="group-run-effort-hint">{m('groupRun.effortHint')}</span>
	{#if show('distance')}<span class="field-error" role="alert">{m(PROBLEM_COPY.distance)}</span>{/if}
	{#if show('pace')}<span class="field-error" role="alert">{m(PROBLEM_COPY.pace)}</span>{/if}

	<EventParkCoursePicker bind:courseId={parkCourseId} bind:refusal={parkCourseRefusal} />

	<div class="field">
		<label for="group-run-place" class="field-label">{m('groupRun.placeLabel')}</label>
		<div class="place-row">
			<input
				id="group-run-place"
				type="text"
				bind:value={place}
				{@attach charLimit(GROUP_RUN_PLACE_MAX, () => place)}
				placeholder={m('groupRun.placePlaceholder')}
				aria-invalid={show('place')}
				aria-describedby="group-run-pin-hint"
				data-testid="group-run-place"
			/>
			<button
				type="button"
				class="btn btn-secondary"
				onclick={findPlace}
				aria-disabled={finding || (place.trim().length < MIN_PLACE_QUERY_LENGTH)}
				data-testid="group-run-place-find"
			>
				{m('groupRun.placeFind')}
			</button>
		</div>
		{#if show('place')}<span class="field-error" role="alert">{m(PROBLEM_COPY.place)}</span>{/if}
		<span class="live-region" role="status">
			{#if findError}<span class="field-error">{findError}</span>{/if}
		</span>
		<span class="hint" id="group-run-pin-hint">{m('groupRun.pinHint')}</span>
		<MapPointPicker bind:lat bind:lng center={mapCenter} idPrefix="group-run-pin" testid="group-run-map-consent" />
		{#if show('point')}<span class="field-error" role="alert" data-testid="group-run-pin-error">{m(PROBLEM_COPY.point)}</span>{/if}
		<span class="hint" id="group-run-meet-public-hint" data-testid="group-run-meet-public-hint">{m('groupRun.meetPublicHint')}</span>
	</div>

	{#if !existing}
		<label class="toggle-row">
			<input type="checkbox" bind:checked={ack} aria-describedby="group-run-meet-public-hint" data-testid="group-run-ack" />
			<span><strong>{m('groupRun.publicPlaceAck')}</strong></span>
		</label>
		<p class="hint public-note" data-testid="group-run-public-note">{m('groupRun.publicNote', { n: GROUP_RUN_LIMIT })}</p>
	{/if}

	{#if error}
		<p class="error" role="alert" data-testid="group-run-error">{error}</p>
	{/if}

	<div class="actions">
		{#if oncancel}
			<button type="button" class="btn btn-outline" onclick={oncancel} disabled={busy}>{m('common.cancel')}</button>
		{/if}
		<button type="submit" class="btn btn-primary" disabled={!agreed} aria-disabled={busy} data-testid="group-run-submit">
			{#if existing}
				{busy ? m('groupRun.saving') : m('groupRun.save')}
			{:else}
				{busy ? m('groupRun.posting') : m('groupRun.post')}
			{/if}
		</button>
	</div>
</form>

<style>
	.when,
	.effort {
		display: grid;
		grid-template-columns: repeat(auto-fit, minmax(10rem, 1fr));
		gap: var(--space-md);
	}
	.pace {
		display: flex;
		align-items: center;
		gap: var(--space-xs);
	}
	.pace input {
		width: 4.5rem;
	}
	.place-row {
		display: flex;
		gap: var(--space-sm);
		align-items: center;
	}
	.place-row input {
		flex: 1;
		min-width: 0;
	}
	.place-row .btn {
		flex: none;
	}
	.field-error {
		color: var(--color-danger-text);
		font-size: 0.85rem;
		font-weight: 400;
	}
	.public-note {
		margin: 0;
	}
</style>
