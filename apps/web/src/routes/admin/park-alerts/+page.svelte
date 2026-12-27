<script lang="ts">
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	// Site-admin review of the NPS alerts the daily closures sweep flagged
	// against park courses (issue #1313 Phase 6, decisions § 2454). A flag never
	// changes a course: the admin reads the alert and closes the course here,
	// or files the flag. Every RPC hard-denies a non-admin at the database;
	// amIAdmin only picks the page chrome.
	import { onMount, tick } from 'svelte';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import Modal from '#lib/components/Modal.svelte';
	import {
		amIAdmin,
		fetchParkAlertOpenClosures,
		fetchParkNpsAlerts,
		reviewParkNpsAlert,
		type ParkNpsAlert,
		type ParkNpsAlertStatus,
	} from '#lib/core/data.ts';
	import { m as t, currentLocale } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { regionSlug } from '#lib/parks/park_courses.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';

	let isAdmin = $state<boolean | null>(null);
	let loading = $state(true);
	let view = $state<ParkNpsAlertStatus>('pending');
	let rows = $state<ParkNpsAlert[]>([]);
	let loadError = $state<string | null>(null);
	let retrying = $state(false);
	let retryButton = $state<HTMLButtonElement | null>(null);
	let tabs = $state<HTMLDivElement | null>(null);
	let busy = $state<number | null>(null);

	let closing = $state<ParkNpsAlert | null>(null);
	let note = $state('');
	let reopensOn = $state('');
	let closeError = $state<string | null>(null);

	const views: ParkNpsAlertStatus[] = ['pending', 'reviewed', 'dismissed'];
	const viewLabel: Record<ParkNpsAlertStatus, MessageKey> = {
		pending: 'admin.parkAlerts.tabPending',
		reviewed: 'admin.parkAlerts.tabReviewed',
		dismissed: 'admin.parkAlerts.tabDismissed',
	};

	function fmtDate(iso: string): string {
		return new Intl.DateTimeFormat(currentLocale(), { dateStyle: 'medium' }).format(new Date(iso));
	}

	function courseHref(row: ParkNpsAlert): string {
		return `/parks/${regionSlug(row.region_code)}/${row.park_slug}/${row.course_slug}`;
	}

	// Tabs switch faster than the queue answers, so only the newest request may
	// land, and the actions follow the tab the rows were read for, not the one
	// that is selected while the next tab is still loading.
	let loadSeq = 0;
	// Reads still out, the dropped ones included, so a test can tell when a
	// late answer has been handled rather than sleeping on it.
	let readsOut = $state(0);
	let rowsView = $state<ParkNpsAlertStatus>('pending');
	// The rows whose own alert closed the course: an alert waiting here again has
	// changed since, and its review may give the new reopening day.
	let closedFor = $state<Set<number>>(new Set());
	let newDays = $state<Record<number, string>>({});

	async function load() {
		const seq = ++loadSeq;
		readsOut++;
		const requested = view;
		let nextRows: ParkNpsAlert[] = [];
		let nextClosedFor = new Set<number>();
		let nextError: string | null = null;
		try {
			[nextRows, nextClosedFor] = await Promise.all([
				fetchParkNpsAlerts(requested),
				requested === 'pending' ? fetchParkAlertOpenClosures() : new Set<number>(),
			]);
		} catch (e) {
			nextError = t('admin.parkAlerts.loadFailed', { error: errorCopy(e, t, 'park alerts queue failed') });
		} finally {
			if (seq === loadSeq) {
				rows = nextRows;
				closedFor = nextClosedFor;
				rowsView = requested;
				loadError = nextError;
			}
			readsOut--;
		}
	}

	// The Retry button leaves the page while the read is out, so focus goes to
	// whatever replaced it: the button again on a second failure, the selected
	// tab once the queue is back.
	async function retry() {
		if (retrying) return;
		retrying = true;
		await load();
		retrying = false;
		await tick();
		if (loadError) retryButton?.focus();
		else tabs?.querySelector<HTMLButtonElement>('[aria-pressed="true"]')?.focus();
	}

	async function selectView(next: ParkNpsAlertStatus) {
		view = next;
		await load();
	}

	async function file(row: ParkNpsAlert, action: 'reviewed' | 'dismissed') {
		if (busy !== null) return;
		busy = row.id;
		try {
			const day = action === 'reviewed' && closedFor.has(row.id) ? newDays[row.id] : null;
			await reviewParkNpsAlert(row.id, action, null, day);
			delete newDays[row.id];
			showToast(t('admin.parkAlerts.done'), 'success');
			await load();
		} catch (e) {
			showToast(t('admin.reports.course.failed', { error: errorCopy(e, t, 'park alert review failed') }), 'error');
		} finally {
			busy = null;
		}
	}

	function openClose(row: ParkNpsAlert) {
		closing = row;
		note = '';
		reopensOn = '';
		closeError = null;
	}

	async function runClose() {
		if (!closing || busy !== null) return;
		if (note.trim() === '') {
			closeError = t('admin.parkAlerts.noteRequired');
			return;
		}
		busy = closing.id;
		closeError = null;
		try {
			await reviewParkNpsAlert(closing.id, 'close', note, reopensOn);
			closing = null;
			showToast(t('admin.reports.course.doneClose'), 'success');
			await load();
		} catch (e) {
			closeError = t('admin.reports.course.failed', { error: errorCopy(e, t, 'park alert close failed') });
		} finally {
			busy = null;
		}
	}

	onMount(async () => {
		await auth.ready();
		isAdmin = await amIAdmin();
		if (isAdmin) await load();
		loading = false;
	});
</script>

<svelte:head><title>{t('admin.parkAlerts.title')}</title></svelte:head>

<div class="page" data-testid="park-alerts-page" data-reads-out={readsOut}>
	{#if loading}
		<p class="muted">…</p>
	{:else if !isAdmin}
		<div class="card-elevated not-authorized" data-testid="park-alerts-not-authorized">
			<PageHeader flush title={t('admin.reports.notAuthorized')} subtitle={t('admin.reports.notAuthorizedHint')} />
		</div>
	{:else}
		<PageHeader flush title={t('admin.parkAlerts.title')} subtitle={t('admin.parkAlerts.subtitle')}>
			<a href="/admin/park-alerts/activity" data-testid="park-alerts-activity-link">{t('admin.parkAlerts.activityLink')}</a>
		</PageHeader>

		<div class="tabs" role="group" aria-label={t('admin.parkAlerts.title')} bind:this={tabs}>
			{#each views as v (v)}
				<button
					type="button"
					class="btn-secondary btn-sm"
					class:active={view === v}
					aria-pressed={view === v}
					onclick={() => selectView(v)}
					data-testid={`park-alerts-tab-${v}`}
				>
					{t(viewLabel[v])}
				</button>
			{/each}
		</div>

		{#if retrying}
			<p class="muted" role="status">{t('admin.reports.loading')}</p>
		{:else if loadError}
			<EmptyState icon="error" tone="danger" title={loadError} role="alert" data-testid="park-alerts-load-error">
				{#snippet actions()}
					<button type="button" class="btn btn-outline" bind:this={retryButton} onclick={retry} data-testid="park-alerts-load-retry">
						{t('admin.reports.retry')}
					</button>
				{/snippet}
			</EmptyState>
		{:else if rows.length === 0}
			<EmptyState icon="park" title={t('admin.parkAlerts.empty')} data-testid="park-alerts-empty" />
		{:else}
			<ul class="alert-queue">
				{#each rows as row (row.id)}
					<li class="card-elevated" data-testid="park-alert-row" data-course={row.course_slug}>
						<div class="row-head">
							<a href={courseHref(row)}><strong>{row.course_name}</strong></a>
							<span class="muted">{row.park_name}</span>
						</div>
						<p class="alert-title"><span class="category">{row.category}</span> {row.title}</p>
						{#if row.description}
							<p class="description">{row.description}</p>
						{/if}
						<p class="muted meta">
							{#if row.matched_trail}
								<span class="matched" data-testid="park-alert-evidence" data-match={row.match}>
									{t(row.match === 'trail_unclear' ? 'admin.parkAlerts.matchTrailUnclear' : 'admin.parkAlerts.matchTrail', {
										trail: row.matched_trail,
									})}: <q>{row.matched_text}</q>
								</span>
							{:else}
								{row.match === 'park_wide' ? t('admin.parkAlerts.matchParkWide') : t('admin.parkAlerts.matchNamed')}
							{/if}
							· {t('admin.parkAlerts.firstSeen', { date: fmtDate(row.first_seen_at) })}
							{#if row.gone_at}
								· <span data-testid="park-alert-gone">{t('admin.parkAlerts.gone')}</span>
							{/if}
						</p>
						{#if rowsView === 'pending' && closedFor.has(row.id)}
							<div class="editor-form new-day">
								<p class="hint" id={`park-alert-changed-${row.id}`}>{t('admin.parkAlerts.changedSinceClosed')}</p>
								<label for={`park-alert-new-day-${row.id}`}>{t('admin.parkAlerts.reopensOn')}</label>
								<input
									id={`park-alert-new-day-${row.id}`}
									type="date"
									bind:value={newDays[row.id]}
									aria-describedby={`park-alert-changed-${row.id}`}
									data-testid="park-alert-new-day"
								/>
							</div>
						{:else if row.course_status === 'closed'}
							<p class="hint">{t('admin.parkAlerts.courseClosed')}</p>
						{/if}
						<div class="actions">
							{#if rowsView === 'pending' && row.course_status !== 'closed'}
								<button class="btn-danger btn-sm" type="button" onclick={() => openClose(row)} data-testid="park-alert-close">
									{t('admin.reports.course.close')}
								</button>
							{/if}
							{#if rowsView === 'pending'}
								<button
									class="btn-secondary btn-sm"
									type="button"
									aria-disabled={busy === row.id}
									onclick={handsFocus(() => file(row, 'reviewed'))}
									data-testid="park-alert-reviewed"
								>
									{t('admin.parkAlerts.markReviewed')}
								</button>
								<button
									class="btn-secondary btn-sm"
									type="button"
									aria-disabled={busy === row.id}
									onclick={handsFocus(() => file(row, 'dismissed'))}
									data-testid="park-alert-dismiss"
								>
									{t('admin.parkAlerts.dismiss')}
								</button>
							{/if}
							{#if row.url}
								<a class="btn-secondary btn-sm" href={row.url} target="_blank" rel="noopener noreferrer nofollow">
									{t('admin.parkAlerts.readAlert')}
								</a>
							{/if}
						</div>
					</li>
				{/each}
			</ul>
		{/if}
	{/if}
</div>

<Modal
	open={closing !== null}
	onclose={() => (closing = null)}
	title={t('admin.reports.course.confirmCloseTitle')}
	narrow
	data-testid="park-alert-close-dialog"
>
	<form
		class="editor-form"
		onsubmit={(e) => {
			e.preventDefault();
			void runClose();
		}}
	>
		<p>{t('admin.parkAlerts.closeBody')}</p>
		<label for="park-alert-close-note">{t('admin.reports.course.noteLabel')}</label>
		<textarea
			id="park-alert-close-note"
			rows="3"
			maxlength="500"
			placeholder={t('admin.reports.course.notePlaceholder')}
			bind:value={note}
			data-testid="park-alert-close-note"
		></textarea>
		<label for="park-alert-reopens-on">{t('admin.parkAlerts.reopensOn')}</label>
		<input
			id="park-alert-reopens-on"
			type="date"
			bind:value={reopensOn}
			aria-describedby="park-alert-reopens-on-hint"
			data-testid="park-alert-reopens-on"
		/>
		<p id="park-alert-reopens-on-hint" class="hint">{t('admin.parkAlerts.reopensOnHint')}</p>
		{#if closeError}
			<p class="error" role="alert">{closeError}</p>
		{/if}
		<div class="modal-actions">
			<button class="btn-secondary" type="button" onclick={() => (closing = null)}>{t('common.cancel')}</button>
			<button class="btn-danger" type="submit" aria-disabled={busy !== null} data-testid="park-alert-close-confirm">
				{t('admin.reports.course.close')}
			</button>
		</div>
	</form>
</Modal>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
		max-width: 64rem;
	}
	.muted {
		color: var(--color-text-secondary);
	}
	.not-authorized {
		padding: var(--space-xl);
	}
	.tabs {
		display: flex;
		gap: var(--space-sm);
		flex-wrap: wrap;
	}
	.tabs .active {
		border-color: var(--color-primary);
		color: var(--color-primary);
	}
	.alert-queue {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
	}
	.alert-queue li {
		padding: var(--space-lg);
	}
	.row-head {
		display: flex;
		gap: var(--space-sm);
		align-items: baseline;
		flex-wrap: wrap;
	}
	.alert-title {
		margin: var(--space-sm) 0 0;
		font-weight: 600;
		overflow-wrap: anywhere;
	}
	.category {
		font-size: 0.75rem;
		font-weight: 600;
		text-transform: uppercase;
		letter-spacing: 0.04em;
		color: var(--color-warning-text);
		margin-inline-end: 0.4rem;
	}
	.description {
		margin: var(--space-xs, 0.25rem) 0 0;
		overflow-wrap: anywhere;
	}
	.matched {
		overflow-wrap: anywhere;
	}
	.meta {
		margin: var(--space-sm) 0 0;
		font-size: 0.85rem;
	}
	.hint {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
		margin: var(--space-sm) 0 0;
	}
	.new-day {
		max-width: 32rem;
	}
	.actions {
		display: flex;
		gap: var(--space-sm);
		flex-wrap: wrap;
		margin-top: var(--space-md);
	}
	.modal-actions {
		display: flex;
		justify-content: flex-end;
		gap: var(--space-sm);
		margin-top: var(--space-md);
	}
	.error {
		color: var(--color-danger-text);
	}
</style>
