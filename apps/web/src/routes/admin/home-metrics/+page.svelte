<script lang="ts">
	import { onMount, tick } from 'svelte';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import {
		amIAdmin,
		fetchCoachEngagementWeeks,
		fetchNearYouSupply,
		fetchNewAccountActivationWeeks,
		fetchPlanCompletionWeeks,
		type CoachEngagementWeek,
		type NearYouSupply,
		type NewAccountActivationWeek,
		type PlanCompletionWeek,
	} from '#lib/core/data.ts';
	import { m as t, currentLocale } from '#lib/i18n/store.svelte.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import {
		ACTIVATION_ACTIONS,
		HOME_REDESIGN_DATE,
		activationCells,
		formatPct,
		formatWeekStart,
		isCurrentWeek,
		leansOnContent,
		supplyRows,
		weekContains,
	} from './home_metrics.ts';

	let isAdmin = $state<boolean | null>(null);
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	let olderLoading = $state(false);
	let coachWeeks = $state<CoachEngagementWeek[]>([]);
	let planWeeks = $state<PlanCompletionWeek[]>([]);
	let supply = $state<NearYouSupply | null>(null);
	let activationWeeks = $state<NewAccountActivationWeek[]>([]);
	let activationError = $state<string | null>(null);
	let activationLoading = $state(false);
	let olderRetry = $state<HTMLButtonElement | null>(null);
	let olderHeading = $state<HTMLHeadingElement | null>(null);
	let activationRetry = $state<HTMLButtonElement | null>(null);
	let activationHeading = $state<HTMLHeadingElement | null>(null);
	const now = new Date();

	const coachEmpty = $derived(coachWeeks.every((w) => w.active_runners === 0));
	const planEmpty = $derived(planWeeks.every((w) => w.scheduled_days === 0));
	const activationEmpty = $derived(activationWeeks.every((w) => w.new_accounts === 0));

	function weekLabel(weekStart: string): string {
		return formatWeekStart(weekStart, currentLocale());
	}

	function pct(value: number | null): string {
		return formatPct(value, currentLocale()) ?? t('admin.homeMetrics.noPct');
	}

	function isRedesign(weekStart: string): boolean {
		return weekContains(weekStart, HOME_REDESIGN_DATE);
	}

	function failed(e: unknown): string {
		return t('admin.homeMetrics.loadFailed', { error: errorCopy(e, t, 'admin.homeMetrics.loadFailed') });
	}

	async function loadOlder() {
		if (olderLoading) return;
		olderLoading = true;
		loadError = null;
		try {
			[coachWeeks, planWeeks, supply] = await Promise.all([
				fetchCoachEngagementWeeks(),
				fetchPlanCompletionWeeks(),
				fetchNearYouSupply(),
			]);
		} catch (e) {
			loadError = failed(e);
		} finally {
			olderLoading = false;
		}
	}

	async function loadActivation() {
		if (activationLoading) return;
		activationLoading = true;
		activationError = null;
		try {
			activationWeeks = await fetchNewAccountActivationWeeks();
		} catch (e) {
			activationError = failed(e);
		} finally {
			activationLoading = false;
		}
	}

	// The Retry button leaves the page while its read is out, so focus goes
	// to whatever replaced it: the button again on a second failure, the
	// section heading once the figures are back.
	async function retryOlder() {
		const cohorts = activationError ? loadActivation() : null;
		await loadOlder();
		await tick();
		(loadError ? olderRetry : olderHeading)?.focus();
		await cohorts;
	}

	async function retryActivation() {
		await loadActivation();
		await tick();
		(activationError ? activationRetry : activationHeading)?.focus();
	}

	onMount(async () => {
		await auth.ready();
		isAdmin = await amIAdmin();
		if (isAdmin) await Promise.all([loadOlder(), loadActivation()]);
		loading = false;
	});
</script>

<svelte:head><title>{t('admin.homeMetrics.title')}</title></svelte:head>

{#snippet weekCell(weekStart: string)}
	<th scope="row">
		{weekLabel(weekStart)}
		{#if isRedesign(weekStart)}
			<span class="chip chip-accent" data-testid="home-metrics-redesign">{t('admin.homeMetrics.redesign')}</span>
		{/if}
		{#if isCurrentWeek(weekStart, now)}
			<span class="chip">{t('admin.homeMetrics.inProgress')}</span>
		{/if}
	</th>
{/snippet}

<div class="page">
	{#if loading}
		<p class="muted">…</p>
	{:else if !isAdmin}
		<div class="card-elevated not-authorized" data-testid="home-metrics-not-authorized">
			<PageHeader flush title={t('admin.homeMetrics.notAuthorized')} subtitle={t('admin.homeMetrics.notAuthorizedHint')} />
		</div>
	{:else}
		<PageHeader flush title={t('admin.homeMetrics.title')} subtitle={t('admin.homeMetrics.subtitle')}>
			<p class="muted note">
				{t('admin.homeMetrics.redesignNote', { date: weekLabel(HOME_REDESIGN_DATE) })}
			</p>
		</PageHeader>

		{#if olderLoading}
			<p class="muted" role="status" data-testid="home-metrics-loading">{t('admin.reports.loading')}</p>
		{:else if loadError}
			<EmptyState icon="error" tone="danger" title={loadError} role="alert" data-testid="home-metrics-load-error">
				{#snippet actions()}
					<button
						type="button"
						class="btn btn-outline"
						bind:this={olderRetry}
						onclick={retryOlder}
						data-testid="home-metrics-load-retry"
					>
						{t('admin.reports.retry')}
					</button>
				{/snippet}
			</EmptyState>
		{:else}
			<section class="card-elevated" aria-labelledby="home-metrics-coach-heading">
				<h2 id="home-metrics-coach-heading" tabindex="-1" bind:this={olderHeading}>{t('admin.homeMetrics.coachHeading')}</h2>
				<p class="muted hint">{t('admin.homeMetrics.coachHint')}</p>
				<p class="muted hint" data-testid="home-metrics-coach-note">{t('admin.homeMetrics.coachEntryNote')}</p>
				{#if coachEmpty}
					<EmptyState
						icon="chat"
						headingLevel={3}
						title={t('admin.homeMetrics.coachEmpty')}
						data-testid="home-metrics-coach-empty"
					/>
				{:else}
					<div class="table-scroll">
						<table data-testid="home-metrics-coach">
							<thead>
								<tr>
									<th scope="col">{t('admin.homeMetrics.colWeek')}</th>
									<th scope="col" class="num">{t('admin.homeMetrics.colActive')}</th>
									<th scope="col" class="num">{t('admin.homeMetrics.colCoached')}</th>
									<th scope="col" class="num">{t('admin.homeMetrics.colPct')}</th>
								</tr>
							</thead>
							<tbody>
								{#each coachWeeks as w (w.week_start)}
									<tr
										class:redesign={isRedesign(w.week_start)}
										data-testid="home-metrics-coach-row"
										data-week={w.week_start}
									>
										{@render weekCell(w.week_start)}
										<td class="num">{w.active_runners}</td>
										<td class="num">{w.coached_runners}</td>
										<td class="num pct">{pct(w.coached_pct)}</td>
									</tr>
								{/each}
							</tbody>
						</table>
					</div>
				{/if}
			</section>

			<section class="card-elevated" aria-labelledby="home-metrics-plan-heading">
				<h2 id="home-metrics-plan-heading">{t('admin.homeMetrics.planHeading')}</h2>
				<p class="muted hint">{t('admin.homeMetrics.planHint')}</p>
				{#if planEmpty}
					<EmptyState
						icon="event_available"
						headingLevel={3}
						title={t('admin.homeMetrics.planEmpty')}
						data-testid="home-metrics-plan-empty"
					/>
				{:else}
					<div class="table-scroll">
						<table data-testid="home-metrics-plan">
							<thead>
								<tr>
									<th scope="col">{t('admin.homeMetrics.colWeek')}</th>
									<th scope="col" class="num">{t('admin.homeMetrics.colScheduled')}</th>
									<th scope="col" class="num">{t('admin.homeMetrics.colCompleted')}</th>
									<th scope="col" class="num">{t('admin.homeMetrics.colPct')}</th>
								</tr>
							</thead>
							<tbody>
								{#each planWeeks as w (w.week_start)}
									<tr
										class:redesign={isRedesign(w.week_start)}
										data-testid="home-metrics-plan-row"
										data-week={w.week_start}
									>
										{@render weekCell(w.week_start)}
										<td class="num">{w.scheduled_days}</td>
										<td class="num">{w.completed_days}</td>
										<td class="num pct">{pct(w.completed_pct)}</td>
									</tr>
								{/each}
							</tbody>
						</table>
					</div>
				{/if}
			</section>

			{#if supply}
				<section class="card-elevated" aria-labelledby="home-metrics-supply-heading">
					<h2 id="home-metrics-supply-heading">{t('admin.homeMetrics.supplyHeading')}</h2>
					<p class="muted hint">{t('admin.homeMetrics.supplyHint')}</p>
					<p class="muted hint" data-testid="home-metrics-supply-verdict">
						{leansOnContent(supply) ? t('admin.homeMetrics.supplyLeansContent') : t('admin.homeMetrics.supplyLeansSocial')}
					</p>
					<div class="table-scroll">
						<table data-testid="home-metrics-supply">
							<thead>
								<tr>
									<th scope="col">{t('admin.homeMetrics.colKind')}</th>
									<th scope="col" class="num">{t('admin.homeMetrics.colCount')}</th>
								</tr>
							</thead>
							<tbody>
								{#each supplyRows(supply) as row (row.kind)}
									<tr data-testid="home-metrics-supply-row" data-kind={row.kind}>
										<th scope="row">{t(`admin.homeMetrics.supply.${row.kind}` as MessageKey)}</th>
										<td class="num">{row.count}</td>
									</tr>
								{/each}
							</tbody>
						</table>
					</div>
				</section>
			{/if}
		{/if}

		<section class="card-elevated" aria-labelledby="home-metrics-activation-heading">
			<h2 id="home-metrics-activation-heading" tabindex="-1" bind:this={activationHeading}>{t('admin.homeMetrics.activationHeading')}</h2>
			<p class="muted hint">{t('admin.homeMetrics.activationHint')}</p>
			<p class="muted hint">{t('admin.homeMetrics.activationOpenNote')}</p>
			{#if activationLoading}
				<p class="muted" role="status" data-testid="home-metrics-activation-loading">{t('admin.reports.loading')}</p>
			{:else if activationError}
				<EmptyState
					icon="error"
					tone="danger"
					headingLevel={3}
					title={activationError}
					role="alert"
					data-testid="home-metrics-activation-error"
				>
					{#snippet actions()}
						<button
							type="button"
							class="btn btn-outline"
							bind:this={activationRetry}
							onclick={retryActivation}
							data-testid="home-metrics-activation-retry"
						>
							{t('admin.reports.retry')}
						</button>
					{/snippet}
				</EmptyState>
			{:else if activationEmpty}
				<EmptyState
					icon="person_add"
					headingLevel={3}
					title={t('admin.homeMetrics.activationEmpty')}
					data-testid="home-metrics-activation-empty"
				/>
			{:else}
				<div class="table-scroll">
					<table data-testid="home-metrics-activation">
						<thead>
							<tr>
								<th scope="col">{t('admin.homeMetrics.colWeek')}</th>
								<th scope="col" class="num">{t('admin.homeMetrics.colNewAccounts')}</th>
								{#each ACTIVATION_ACTIONS as action (action)}
									<th scope="col" class="num">{t(`admin.homeMetrics.activation.${action}` as MessageKey)}</th>
								{/each}
							</tr>
						</thead>
						<tbody>
							{#each activationWeeks as w (w.week_start)}
								<tr
									data-testid="home-metrics-activation-row"
									data-week={w.week_start}
									data-complete={w.complete}
								>
									<th scope="row">
										{weekLabel(w.week_start)}
										{#if !w.complete}
											<span class="chip" data-testid="home-metrics-activation-open">
												{t('admin.homeMetrics.activationOpen')}
											</span>
										{/if}
									</th>
									<td class="num">{w.new_accounts}</td>
									{#each activationCells(w) as cell (cell.action)}
										<td class="num" data-action={cell.action}>
											{cell.count}
											{#if cell.pct !== null}
												<span class="pct share">{pct(cell.pct)}</span>
											{/if}
										</td>
									{/each}
								</tr>
							{/each}
						</tbody>
					</table>
				</div>
			{/if}
		</section>
	{/if}
</div>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
		display: flex;
		flex-direction: column;
		gap: var(--space-lg);
	}
	h2 {
		margin: 0 0 var(--space-xs);
		font-size: 1.05rem;
	}
	section {
		padding: var(--space-lg);
	}
	.muted {
		color: var(--color-text-secondary);
	}
	.hint,
	.note {
		font-size: 0.85rem;
	}
	.hint {
		margin: 0 0 var(--space-sm);
	}
	.note {
		margin: 0;
	}
	.not-authorized {
		padding: var(--space-xl);
	}
	.table-scroll {
		overflow-x: auto;
	}
	table {
		width: 100%;
		border-collapse: collapse;
		font-size: 0.9rem;
	}
	th,
	td {
		padding: var(--space-sm);
		border-bottom: 1px solid var(--color-border);
		text-align: start;
		vertical-align: top;
	}
	thead th {
		color: var(--color-text-secondary);
		font-weight: 600;
	}
	tbody th {
		font-weight: 500;
		white-space: nowrap;
	}
	tr.redesign th,
	tr.redesign td {
		border-top: 2px solid var(--color-primary);
	}
	.num {
		text-align: end;
		font-variant-numeric: tabular-nums;
		white-space: nowrap;
	}
	.pct {
		font-weight: 600;
	}
	.share {
		margin-inline-start: 0.4rem;
	}
	.chip {
		display: inline-block;
		margin-inline-start: 0.3rem;
		padding: 0.1rem 0.45rem;
		border-radius: var(--radius-sm);
		background: var(--chip-bg);
		color: var(--chip-fg);
		font-size: 0.78rem;
		font-weight: 500;
	}
	.chip-accent {
		background: var(--color-primary);
		color: var(--color-on-primary);
	}
</style>
