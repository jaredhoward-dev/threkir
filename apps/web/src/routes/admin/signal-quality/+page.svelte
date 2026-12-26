<script lang="ts">
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { onMount, tick } from 'svelte';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import {
		amIAdmin,
		fetchSignalQualityFlagged,
		fetchSignalQualitySummary,
		type SignalQualityFlaggedRun,
		type SignalQualityMetricRow,
	} from '#lib/core/data.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { m as t, currentLocale } from '#lib/i18n/store.svelte.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { aroundSlot } from '#lib/i18n/slot_parts.ts';
	import { adminEffortHref } from '#lib/parks/admin_effort_link.ts';
	import {
		SIGNAL_FLAGS,
		beyondThreshold,
		flaggedShare,
		formatMetricValue,
		formatThreshold,
		isSignalFlag,
		isSignalMetric,
		metricValues,
		thresholdsFor,
		type SignalFlag,
		type SignalMetric,
	} from './signal_quality.ts';
	import { SignalQualityLoader } from './signal_quality_load.ts';

	const PAGE_SIZE = 50;

	let isAdmin = $state<boolean | null>(null);
	let loading = $state(true);
	let loadError = $state<string | null>(null);
	let retrying = $state(false);
	let retryButton = $state<HTMLButtonElement | null>(null);
	let summaryHeading = $state<HTMLHeadingElement | null>(null);
	let summary = $state<SignalQualityMetricRow[]>([]);
	let runs = $state<SignalQualityFlaggedRun[]>([]);
	let flagFilter = $state<SignalFlag | ''>('');
	let runsLoading = $state(false);
	let runsError = $state<string | null>(null);
	let runsAppend = false;
	let runsRetryButton = $state<HTMLButtonElement | null>(null);
	let runsHeading = $state<HTMLHeadingElement | null>(null);
	let hasMore = $state(false);

	// The version the summary resolved; every flagged-runs page is pinned to it
	// (decisions § 2657), so a bump between the reads cannot mix versions.
	let version = $state<number | null>(null);
	const loader = new SignalQualityLoader(
		{ summary: () => fetchSignalQualitySummary(), flagged: fetchSignalQualityFlagged },
		PAGE_SIZE,
	);
	const thresholds = $derived(thresholdsFor(version));
	const totalRuns = $derived(summary[0]?.runs ?? 0);
	const metricRows = $derived(summary.filter((r): r is SignalQualityMetricRow & { metric: SignalMetric } => isSignalMetric(r.metric)));

	function metricLabel(metric: SignalMetric): string {
		return t(`admin.signalQuality.metric.${metric}` as MessageKey);
	}

	function flagLabel(flag: string): string {
		return isSignalFlag(flag) ? t(`admin.signalQuality.flag.${flag}` as MessageKey) : flag;
	}

	function value(metric: SignalMetric, v: number | null): string {
		return formatMetricValue(metric, v, currentLocale()) ?? t('admin.signalQuality.noValue');
	}

	function threshold(metric: SignalMetric): string {
		return formatThreshold(thresholds, metric, currentLocale()) ?? t('admin.signalQuality.noValue');
	}

	function share(flagged: number, measured: number): string {
		const s = flaggedShare(flagged, measured);
		return s === null
			? t('admin.signalQuality.noValue')
			: new Intl.NumberFormat(currentLocale(), { style: 'percent', maximumFractionDigits: 1 }).format(s);
	}

	function dateTime(iso: string): string {
		const d = Date.parse(iso);
		if (Number.isNaN(d)) return iso;
		return new Intl.DateTimeFormat(currentLocale(), { dateStyle: 'medium', timeStyle: 'short' }).format(d);
	}

	function km(m: number | null): string {
		if (m === null) return t('admin.signalQuality.noValue');
		return new Intl.NumberFormat(currentLocale(), { style: 'unit', unit: 'kilometer', maximumFractionDigits: 2 }).format(
			m / 1000,
		);
	}

	function flaggedMetrics(run: SignalQualityFlaggedRun): { metric: SignalMetric; value: number | null }[] {
		const values = metricValues(run.findings);
		const own = thresholdsFor(run.detector_version);
		return (Object.keys(values) as SignalMetric[])
			.filter((metric) => beyondThreshold(own, metric, values[metric]))
			.map((metric) => ({ metric, value: values[metric] }));
	}

	async function loadRuns(append: boolean) {
		runsLoading = true;
		runsError = null;
		runsAppend = append;
		const result = await loader.runsPage(flagFilter || null, append);
		if (result.kind === 'stale') return;
		runsLoading = false;
		if (result.kind === 'error') {
			runsError = t('admin.signalQuality.loadFailed', {
				error: errorCopy(result.error, t, 'admin.signalQuality.loadFailed'),
			});
		} else {
			runs = result.runs;
			hasMore = result.hasMore;
		}
	}

	let runsBeforeMore = 0;
	const runRows = () => document.querySelectorAll<HTMLElement>('[data-testid="signal-quality-run"]');
	const firstAddedRun = () => runRows()[runsBeforeMore] ?? runsHeading;

	async function loadMoreRuns() {
		if (runsLoading) return;
		runsBeforeMore = runs.length;
		await loadRuns(true);
	}

	async function load() {
		loadError = null;
		try {
			summary = await loader.summary();
			version = loader.version;
		} catch (e) {
			loadError = t('admin.signalQuality.loadFailed', { error: errorCopy(e, t, 'admin.signalQuality.loadFailed') });
			return;
		}
		await loadRuns(false);
	}

	// A Retry button leaves the page while its read is out, so focus goes to
	// whatever replaced it: the button again on a second failure, the section
	// heading once the figures are back.
	async function retry() {
		if (retrying) return;
		retrying = true;
		await load();
		retrying = false;
		await tick();
		(loadError ? retryButton : summaryHeading)?.focus();
	}

	// A failed "load more" keeps the pages already read, so its retry asks for
	// the same next page rather than starting the list again.
	async function retryRuns() {
		if (runsLoading) return;
		await loadRuns(runsAppend);
		await tick();
		(runsError ? runsRetryButton : runsHeading)?.focus();
	}

	onMount(async () => {
		await auth.ready();
		isAdmin = await amIAdmin();
		if (isAdmin) await load();
		loading = false;
	});
</script>

<svelte:head><title>{t('admin.signalQuality.title')}</title></svelte:head>

<div class="page">
	{#if loading}
		<p class="muted">…</p>
	{:else if !isAdmin}
		<div class="card-elevated not-authorized" data-testid="signal-quality-not-authorized">
			<PageHeader
				flush
				title={t('admin.signalQuality.notAuthorized')}
				subtitle={t('admin.signalQuality.notAuthorizedHint')}
			/>
		</div>
	{:else}
		<PageHeader flush title={t('admin.signalQuality.title')} subtitle={t('admin.signalQuality.subtitle')}>
			{#if version !== null}
				<p class="muted note" data-testid="signal-quality-version">
					{t('admin.signalQuality.versionNote', { version, runs: totalRuns })}
				</p>
			{/if}
		</PageHeader>

		{#if retrying}
			<p class="muted" role="status">{t('admin.reports.loading')}</p>
		{:else if loadError}
			<EmptyState icon="error" tone="danger" title={loadError} role="alert" data-testid="signal-quality-load-error">
				{#snippet actions()}
					<button type="button" class="btn btn-outline" bind:this={retryButton} onclick={retry} data-testid="signal-quality-load-retry">
						{t('admin.reports.retry')}
					</button>
				{/snippet}
			</EmptyState>
		{:else if version === null}
			<EmptyState
				icon="satellite_alt"
				title={t('admin.signalQuality.empty')}
				text={t('admin.signalQuality.emptyHint')}
				data-testid="signal-quality-empty"
			/>
		{:else}
			<section class="card-elevated" aria-labelledby="signal-quality-summary-heading">
				<h2 id="signal-quality-summary-heading" tabindex="-1" bind:this={summaryHeading}>{t('admin.signalQuality.summaryHeading')}</h2>
				<p class="muted hint">{t('admin.signalQuality.summaryHint')}</p>
				{#if thresholds === null}
					<p class="hint unknown" role="status" data-testid="signal-quality-thresholds-unknown">
						{t('admin.signalQuality.thresholdsUnknown', { version })}
					</p>
				{/if}
				<div class="table-scroll">
					<table data-testid="signal-quality-summary">
						<thead>
							<tr>
								<th scope="col">{t('admin.signalQuality.colMetric')}</th>
								<th scope="col" class="num">{t('admin.signalQuality.colThreshold')}</th>
								<th scope="col" class="num">{t('admin.signalQuality.colMeasured')}</th>
								<th scope="col" class="num">{t('admin.signalQuality.colFlagged')}</th>
								<th scope="col" class="num">p10</th>
								<th scope="col" class="num">p50</th>
								<th scope="col" class="num">p90</th>
								<th scope="col" class="num">p99</th>
							</tr>
						</thead>
						<tbody>
							{#each metricRows as r (r.metric)}
								<tr data-testid="signal-quality-metric-row" data-metric={r.metric}>
									<th scope="row">
										{metricLabel(r.metric)}
										<span class="muted flag-name">{flagLabel(r.flag)}</span>
									</th>
									<td class="num">{threshold(r.metric)}</td>
									<td class="num">{r.measured} / {r.runs}</td>
									<td class="num">{r.flagged} ({share(r.flagged, r.measured)})</td>
									{#each [r.p10, r.p50, r.p90, r.p99] as p, i (i)}
										<td class="num" class:beyond={beyondThreshold(thresholds, r.metric, p)}>{value(r.metric, p)}</td>
									{/each}
								</tr>
							{/each}
						</tbody>
					</table>
				</div>
				<p class="muted hint">{t('admin.signalQuality.beyondNote')}</p>
			</section>

			<section class="card-elevated" aria-labelledby="signal-quality-runs-heading">
				<h2 id="signal-quality-runs-heading" tabindex="-1" bind:this={runsHeading}>{t('admin.signalQuality.runsHeading')}</h2>
				<p class="muted hint">{t('admin.signalQuality.runsHint')}</p>
				<label class="filter">
					<span>{t('admin.signalQuality.filterLabel')}</span>
					<select
						bind:value={flagFilter}
						onchange={() => void loadRuns(false)}
						data-testid="signal-quality-flag-filter"
					>
						<option value="">{t('admin.signalQuality.filterAll')}</option>
						{#each SIGNAL_FLAGS as f (f)}
							<option value={f}>{flagLabel(f)}</option>
						{/each}
					</select>
				</label>

				{#if runsError}
					<EmptyState
						icon="error"
						tone="danger"
						headingLevel={3}
						title={runsError}
						role="alert"
						data-testid="signal-quality-runs-error"
					>
						{#snippet actions()}
							<button type="button" class="btn btn-outline" bind:this={runsRetryButton} onclick={retryRuns} data-testid="signal-quality-runs-retry">
								{t('admin.reports.retry')}
							</button>
						{/snippet}
					</EmptyState>
				{:else if runs.length === 0 && !runsLoading}
					<EmptyState
						icon="check_circle"
						headingLevel={3}
						title={t('admin.signalQuality.runsEmpty')}
						data-testid="signal-quality-runs-empty"
					/>
				{:else}
					<ul class="runs" data-testid="signal-quality-runs">
						{#each runs as run (run.run_id)}
							<li data-testid="signal-quality-run" data-run={run.run_id}>
								<div class="run-head">
									<span class="run-when">{dateTime(run.started_at)}</span>
									<span class="muted">{run.activity_type ?? ''} · {km(run.distance_m)}</span>
									{#each run.flags as f (f)}
										<span class="chip">{flagLabel(f)}</span>
									{/each}
								</div>
								<ul class="values">
									{#each flaggedMetrics(run) as fm (fm.metric)}
										{@const parts = aroundSlot((slot) => t('common.labelValue', { label: metricLabel(fm.metric), value: slot }))}
										<li>
											{parts.before}<strong>{value(fm.metric, fm.value)}</strong>{parts.after}
											<span class="muted">({threshold(fm.metric)})</span>
										</li>
									{/each}
								</ul>
								<div class="run-links">
									{#each run.effort_ids as id, i (id)}
										<a href={adminEffortHref(id)} data-testid="signal-quality-effort-link">
											{t('admin.signalQuality.effortLink', { n: i + 1 })}
										</a>
									{/each}
								</div>
								<details>
									<summary>{t('admin.signalQuality.findings')}</summary>
									<p class="muted mono">{t('admin.signalQuality.runId', { id: run.run_id })}</p>
									<pre>{JSON.stringify(run.findings, null, 2)}</pre>
								</details>
							</li>
						{/each}
					</ul>
					{#if hasMore}
						<button
							class="btn btn-secondary"
							type="button"
							aria-disabled={runsLoading}
							aria-busy={runsLoading}
							onclick={handsFocus(loadMoreRuns, () => runsRetryButton ?? firstAddedRun())}
							data-testid="signal-quality-more"
						>
							{t('admin.signalQuality.loadMore')}
						</button>
					{/if}
				{/if}
			</section>
		{/if}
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
	.unknown {
		color: var(--color-warning-text);
		font-weight: 600;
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
	}
	.flag-name {
		display: block;
		font-size: 0.78rem;
		font-weight: 400;
	}
	.num {
		text-align: end;
		font-variant-numeric: tabular-nums;
		white-space: nowrap;
	}
	.beyond {
		color: var(--color-danger-text);
		font-weight: 600;
	}
	.filter {
		display: inline-flex;
		flex-direction: column;
		gap: var(--space-xs);
		margin-bottom: var(--space-md);
		font-size: 0.85rem;
	}
	.runs {
		list-style: none;
		margin: 0 0 var(--space-md);
		padding: 0;
	}
	.runs > li {
		padding: var(--space-sm) 0;
		border-bottom: 1px solid var(--color-border);
	}
	.run-head {
		display: flex;
		flex-wrap: wrap;
		align-items: baseline;
		gap: var(--space-sm);
	}
	.run-when {
		font-weight: 600;
	}
	.values {
		margin: var(--space-xs) 0;
		padding-inline-start: 1.2rem;
		font-size: 0.9rem;
	}
	.run-links {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
		font-size: 0.85rem;
	}
	.chip {
		display: inline-block;
		padding: 0.1rem 0.45rem;
		border-radius: var(--radius-sm);
		background: var(--chip-bg);
		color: var(--chip-fg);
		font-size: 0.78rem;
		font-weight: 500;
	}
	.mono,
	pre {
		font-family: var(--font-mono);
		font-size: 0.8rem;
	}
	pre {
		overflow-x: auto;
		margin: var(--space-xs) 0 0;
	}
</style>
