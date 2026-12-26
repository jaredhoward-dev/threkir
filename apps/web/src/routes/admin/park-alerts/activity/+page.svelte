<script lang="ts">
	// What the park course jobs closed and reopened, what they would have
	// closed or reopened with a switch off, and where the alerts stand (issue
	// #1647, decisions § 3207, § 3344). Read-only. The RPC hard-denies a non-admin at the
	// database; amIAdmin only picks the page chrome.
	import { onMount, tick } from 'svelte';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import ClosureSourceLink from '#lib/components/ClosureSourceLink.svelte';
	import { amIAdmin, fetchParkAlertActivity } from '#lib/core/data.ts';
	import { m as t, currentLocale } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { regionSlug } from '#lib/parks/park_courses.ts';
	import { readClosureNote } from '#lib/parks/closure_note.ts';
	import {
		ACTIVITY_PERIODS,
		isQuiet,
		outcomeRows,
		type ActivityCourse,
		type ActivityPeriod,
		type AlertOutcome,
		type AlertReopenReason,
		type JobSource,
		type ParkAlertActivity,
	} from '#lib/parks/alert_activity.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';

	let isAdmin = $state(false);
	let booting = $state(true);
	let period = $state<ActivityPeriod>(30);
	let loading = $state(false);
	let activity = $state<ParkAlertActivity | null>(null);
	let loadError = $state<string | null>(null);
	let retryButton = $state<HTMLButtonElement | null>(null);
	let periods = $state<HTMLDivElement | null>(null);

	const outcomeLabel: Record<AlertOutcome, MessageKey> = {
		waiting: 'admin.parkAlerts.activity.waiting',
		ambiguous: 'admin.parkAlerts.activity.ambiguous',
		closed: 'admin.parkAlerts.activity.closed',
		reviewed: 'admin.parkAlerts.activity.reviewed',
		dismissed: 'admin.parkAlerts.activity.dismissed',
	};
	const sourceLabel: Record<JobSource, MessageKey> = {
		alert: 'admin.parkAlerts.activity.sourceAlert',
		failing_runs: 'admin.parkAlerts.activity.sourceFailingRuns',
		season: 'admin.parkAlerts.activity.sourceSeason',
		other: 'admin.parkAlerts.activity.sourceOther',
	};
	const reasonLabel: Record<AlertReopenReason, MessageKey> = {
		alert_ended: 'admin.parkAlerts.activity.reasonAlertEnded',
		end_date: 'admin.parkAlerts.activity.reasonEndDate',
	};

	function fmtWhen(iso: string): string {
		return new Intl.DateTimeFormat(currentLocale(), { dateStyle: 'medium', timeStyle: 'short' }).format(new Date(iso));
	}

	// Periods switch faster than the read answers: only the newest may land.
	let loadSeq = 0;

	async function load() {
		const seq = ++loadSeq;
		loading = true;
		let next: ParkAlertActivity | null = null;
		let nextError: string | null = null;
		try {
			next = await fetchParkAlertActivity(period);
		} catch (e) {
			nextError = t('admin.parkAlerts.activity.loadFailed', { error: errorCopy(e, t, 'park alert activity failed') });
		}
		if (seq !== loadSeq) return;
		activity = next;
		loadError = nextError;
		loading = false;
	}

	// Retry leaves the page while the read is out, so focus goes to the button
	// again on a second failure and to the selected period once it answers.
	async function retry() {
		await load();
		await tick();
		if (loadError) retryButton?.focus();
		else periods?.querySelector<HTMLButtonElement>('[aria-pressed="true"]')?.focus();
	}

	async function selectPeriod(next: ActivityPeriod) {
		period = next;
		await load();
	}

	onMount(async () => {
		await auth.ready();
		isAdmin = await amIAdmin();
		booting = false;
		if (isAdmin) await load();
	});
</script>

<svelte:head><title>{t('admin.parkAlerts.activity.title')}</title></svelte:head>

{#snippet courseLine(row: ActivityCourse)}
	<div class="row-head">
		<a href={`/parks/${regionSlug(row.region_code)}/${row.park_slug}/${row.course_slug}`}><strong>{row.course_name}</strong></a>
		<span class="muted">{row.park_name}</span>
		<span class="muted">{fmtWhen(row.at)}</span>
	</div>
{/snippet}

{#snippet source(row: ActivityCourse)}
	{#if row.url}
		<a href={row.url} target="_blank" rel="noopener noreferrer nofollow">{t('admin.parkAlerts.readAlert')}</a>
	{/if}
{/snippet}

<div class="page" data-testid="park-activity-page">
	{#if booting}
		<p class="muted" role="status">{t('admin.reports.loading')}</p>
	{:else if !isAdmin}
		<div class="card-elevated not-authorized" data-testid="park-activity-not-authorized">
			<PageHeader flush title={t('admin.reports.notAuthorized')} subtitle={t('admin.reports.notAuthorizedHint')} />
		</div>
	{:else}
		<PageHeader
			flush
			title={t('admin.parkAlerts.activity.title')}
			subtitle={t('admin.parkAlerts.activity.subtitle')}
			back={{ href: '/admin/park-alerts', label: t('admin.parkAlerts.title') }}
		/>

		<div class="periods" role="group" aria-label={t('admin.parkAlerts.activity.period')} bind:this={periods}>
			{#each ACTIVITY_PERIODS as days (days)}
				<button
					type="button"
					class="btn-secondary btn-sm"
					class:active={period === days}
					aria-pressed={period === days}
					onclick={() => selectPeriod(days)}
					data-testid={`park-activity-period-${days}`}
				>
					{t('admin.parkAlerts.activity.days', { count: days })}
				</button>
			{/each}
		</div>

		{#if loading}
			<p class="muted" role="status" data-testid="park-activity-loading">{t('admin.reports.loading')}</p>
		{:else if loadError}
			<EmptyState icon="error" tone="danger" title={loadError} role="alert" data-testid="park-activity-load-error">
				{#snippet actions()}
					<button type="button" class="btn btn-outline" bind:this={retryButton} onclick={retry} data-testid="park-activity-load-retry">
						{t('admin.reports.retry')}
					</button>
				{/snippet}
			</EmptyState>
		{:else if activity}
			<p class="muted" data-testid="park-activity-switch" data-on={activity.reopenEnabled}>
				{activity.reopenEnabled ? t('admin.parkAlerts.activity.reopenOn') : t('admin.parkAlerts.activity.reopenOff')}
			</p>
			<p class="muted" data-testid="park-activity-close-switch" data-on={activity.closeEnabled}>
				{activity.closeEnabled ? t('admin.parkAlerts.activity.closeOn') : t('admin.parkAlerts.activity.closeOff')}
			</p>
			{#if isQuiet(activity)}
				<EmptyState icon="park" title={t('admin.parkAlerts.activity.empty')} data-testid="park-activity-empty" />
			{:else}
				<section aria-labelledby="park-activity-counts">
					<h2 id="park-activity-counts">{t('admin.parkAlerts.activity.countsTitle')}</h2>
					<p class="muted">{t('admin.parkAlerts.activity.countsHint')}</p>
					<dl class="counts">
						{#each outcomeRows(activity.outcomes) as row (row.outcome)}
							<div>
								<dt>{t(outcomeLabel[row.outcome])}</dt>
								<dd data-testid={`park-activity-count-${row.outcome}`}>{row.count.toLocaleString(currentLocale())}</dd>
							</div>
						{/each}
					</dl>
				</section>

				{#if !activity.closeEnabled || activity.wouldClose.length > 0}
					<section aria-labelledby="park-activity-would-close">
						<h2 id="park-activity-would-close">{t('admin.parkAlerts.activity.wouldCloseTitle')}</h2>
						{#if activity.wouldClose.length === 0}
							<p class="muted">{t('admin.parkAlerts.activity.none')}</p>
						{:else}
							<p class="muted">{t('admin.parkAlerts.activity.wouldCloseHint')}</p>
							<ul class="rows">
								{#each activity.wouldClose as row (row.id)}
									<li class="card-elevated" data-testid="park-activity-would-close-row" data-course={row.course_slug}>
										{@render courseLine(row)}
										<p>{row.alert_title}</p>
										<p class="muted">
											{row.matched_trail
												? t('admin.parkAlerts.activity.wouldCloseReason', { trail: row.matched_trail })
												: t('admin.parkAlerts.activity.wouldCloseReasonNoTrail')}
										</p>
										{@render source(row)}
									</li>
								{/each}
							</ul>
						{/if}
					</section>
				{/if}

				{#if !activity.reopenEnabled || activity.held.length > 0}
					<section aria-labelledby="park-activity-held">
						<h2 id="park-activity-held">{t('admin.parkAlerts.activity.heldTitle')}</h2>
						{#if activity.held.length === 0}
							<p class="muted">{t('admin.parkAlerts.activity.none')}</p>
						{:else}
							<p class="muted">{t('admin.parkAlerts.activity.heldHint')}</p>
							<ul class="rows">
								{#each activity.held as row (row.id)}
									<li class="card-elevated" data-testid="park-activity-held-row" data-course={row.course_slug}>
										{@render courseLine(row)}
										<p>{t(reasonLabel[row.reason])}: {row.alert_title}</p>
										{@render source(row)}
									</li>
								{/each}
							</ul>
						{/if}
					</section>
				{/if}

				<section aria-labelledby="park-activity-changes">
					<h2 id="park-activity-changes">{t('admin.parkAlerts.activity.changesTitle')}</h2>
					{#if activity.changes.length === 0}
						<p class="muted">{t('admin.parkAlerts.activity.none')}</p>
					{:else}
						<ul class="rows">
							{#each activity.changes as row (row.id)}
								{@const note = readClosureNote(row.note)}
								{@const noteSource = row.url ? null : note.source}
								<li
									class="card-elevated"
									data-testid="park-activity-change-row"
									data-course={row.course_slug}
									data-action={row.action}
									data-source={row.source}
								>
									{@render courseLine(row)}
									<p>
										<strong>
											{row.action === 'close'
												? t('admin.parkAlerts.activity.actionClose')
												: t('admin.parkAlerts.activity.actionReopen')}
										</strong>
										· {t(sourceLabel[row.source])}
									</p>
									{#if note.text || noteSource}
										<p class="muted">
											{note.text}
											{#if noteSource}<ClosureSourceLink source={noteSource} />{/if}
										</p>
									{/if}
									{@render source(row)}
								</li>
							{/each}
						</ul>
					{/if}
				</section>
			{/if}
		{/if}
	{/if}
</div>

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
	.periods {
		display: flex;
		gap: var(--space-sm);
		flex-wrap: wrap;
	}
	.periods .active {
		border-color: var(--color-primary);
		color: var(--color-primary);
	}
	section {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
	}
	h2,
	section p {
		margin: 0;
		overflow-wrap: anywhere;
	}
	.counts {
		margin: 0;
		display: grid;
		grid-template-columns: repeat(auto-fit, minmax(11rem, 1fr));
		gap: var(--space-md);
	}
	.counts dt {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
	}
	.counts dd {
		margin: 0;
		font-size: 1.5rem;
		font-weight: 600;
		font-variant-numeric: tabular-nums;
	}
	.rows {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
	}
	.rows li {
		padding: var(--space-lg);
		display: flex;
		flex-direction: column;
		gap: var(--space-xs, 0.25rem);
		align-items: flex-start;
	}
	.row-head {
		display: flex;
		gap: var(--space-sm);
		align-items: baseline;
		flex-wrap: wrap;
	}
</style>
