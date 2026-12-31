<script lang="ts">
	/// Download my data (issue #1638, owner decisions 2026-12-17, decisions
	/// § 3083): two choices and one button. Everything is the server's account
	/// archive, built off a job the subject may leave; a list of runs is a
	/// spreadsheet file made here at once. The older formats stay under
	/// "Other formats".
	import { onDestroy, onMount } from 'svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { supabase } from '#lib/core/supabase.ts';
	import { TABLES } from '#lib/core/schema.ts';
	import { refusalCode } from '#lib/core/supabase_error.ts';
	import { downloadFile } from '#lib/routes/gpx.ts';
	import { fetchHealthDataConsented } from '#lib/core/data.ts';
	import { createBackup, fetchAllRunRows, type BackupProgress } from '#lib/backup/backup.ts';
	import { exportFileName } from '#lib/backup/export_file_name.ts';
	import { buildRunsCsv, CSV_BYTE_ORDER_MARK, deviceOffsetMinutes } from '#lib/backup/runs_csv.ts';
	import { transferStageKey } from '#lib/backup/stage_labels.ts';
	import { backupShortfall as gradeBackupShortfall, type BackupShortfall } from '#lib/backup/shortfall.ts';
	import { CloudExportError, fetchCloudExportJob, startCloudExport } from '#lib/backup/cloud_export.ts';
	import {
		type CloudExportFormat,
		type CloudExportJob,
		type CloudExportShortfall,
		cloudExportPollDelayMs,
		cloudExportShortfall,
		isCloudExportJobActive,
	} from '#lib/backup/cloud_export_helpers.ts';
	import {
		contentLength,
		exportKeptUntil,
		formatExportSize,
		STRAVA_FILES_PER_UPLOAD,
	} from '#lib/backup/download_my_data.ts';
	import { downloadAgainFormat, downloadPrimary, downloadScreen } from '#lib/backup/download_screen.ts';
	import {
		cardRefusal,
		cardRetryRequest,
		type DownloadFailureNote,
		type DownloadRequest,
		failurePlace,
		retryRequest,
	} from '#lib/backup/download_failures.ts';
	import { getUnit } from '#lib/format/units.svelte.ts';
	import { activeFormatLocale, formatDate } from '#lib/format/time.ts';
	import { rateLimitWait } from '#lib/i18n/rate_limit_message.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { formatList } from '#lib/i18n/list_format.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	let choice = $state<'everything' | 'list'>('everything');
	let starting = $state(false);
	let runCount = $state<number | null>(null);

	let job = $state<CloudExportJob | null>(null);
	let statusUnreadable = $state(false);
	let shortfall = $state<CloudExportShortfall | null>(null);
	let size = $state<number | null>(null);
	let pollTimer: ReturnType<typeof setTimeout> | null = null;
	let pollFailures = 0;
	let failed = $state<DownloadFailureNote | null>(null);
	const building = $derived(job !== null && isCloudExportJobActive(job.status));
	const refusal = $derived(cardRefusal(failed));
	const failedAt = $derived(failed === null ? null : failurePlace(job, failed));
	const screen = $derived(downloadScreen(job, refusal !== null));
	const primary = $derived(downloadPrimary(screen));
	const canShare = typeof navigator !== 'undefined' && typeof navigator.share === 'function';

	let exportingJson = $state(false);
	let exportingGpx = $state(false);
	let backingUp = $state(false);
	let backupProgress = $state<BackupProgress | null>(null);
	let backupShortfall = $state<BackupShortfall | null>(null);
	const busy = $derived(starting || building || exportingJson || exportingGpx || backingUp);

	onMount(async () => {
		await auth.ready();
		if (!auth.user) return;
		void countRuns(auth.user.id);
		try {
			const latest = await fetchCloudExportJob();
			if (latest.status === 'none') return;
			job = latest;
			if (latest.status === 'ready') onReady(latest);
			schedulePoll(0);
		} catch {
			// Nothing asked for yet, or the service is out of reach: the screen
			// still offers a download, and asking says what went wrong.
		}
	});

	onDestroy(clearPoll);

	async function countRuns(userId: string) {
		const { count } = await supabase
			.from(TABLES.runs)
			.select('id', { count: 'exact', head: true })
			.eq('user_id', userId);
		runCount = count ?? null;
	}

	async function download() {
		if (busy) return;
		if (choice === 'list') await handleExportCsv();
		else await requestExport('backup');
	}

	/// One row per run, read whole: `fetchAllRunRows` throws on a read that
	/// failed or stopped short, so a part never downloads as the whole. A
	/// failure stays on the page like a refused Everything: in the failed card,
	/// or on a line of its own beside a download that is building or ready.
	async function handleExportCsv() {
		if (starting) return;
		starting = true;
		failed = null;
		try {
			const rows = await fetchAllRunRows();
			const csv = buildRunsCsv(rows, {
				includeHeartRate: await fetchHealthDataConsented(),
				local: { unit: getUnit(), offsetMinutes: deviceOffsetMinutes },
			});
			downloadFile(CSV_BYTE_ORDER_MARK + csv, exportFileName('runs', 'csv'), 'text/csv');
		} catch (e) {
			failed = { request: { kind: 'list' }, reason: errorCopy(e, m, 'settingsAccount.exportFailed') };
		} finally {
			starting = false;
		}
	}

	async function requestExport(format: CloudExportFormat, fresh = false) {
		starting = format === 'backup';
		exportingGpx = format === 'gpx';
		failed = null;
		try {
			const started = await startCloudExport(format, fresh);
			if (started.kind === 'ready') {
				// The deprecated inline rail answers with the archive itself.
				window.open(started.response.url, '_blank', 'noopener');
				announce(cloudExportShortfall(started.response), started.response.count);
				return;
			}
			statusUnreadable = false;
			pollFailures = 0;
			job = started.job;
			if (started.job.status === 'ready') {
				onReady(started.job);
				showToast(m('settingsAccount.exportReadyNotice'), 'success');
			} else {
				showToast(m('settingsAccount.exportQueued'), 'info');
			}
			schedulePoll(0);
		} catch (e) {
			const code = refusalCode(e);
			const reason =
				code === 'unauthorized'
					? m('settingsAccount.exportReasonSignedOut')
					: code === 'rate_limited'
						? m('settingsAccount.exportReasonRateLimited', {
								wait: rateLimitWait(m, e instanceof CloudExportError ? e.retryAfterS : null),
							})
						: errorCopy(e, m, 'settingsAccount.exportFailed', 'settingsAccount.exportReasonServer');
			failed = { request: { kind: 'server', format }, reason };
		} finally {
			starting = false;
			exportingGpx = false;
		}
	}

	/// Say a finished export once; a short one says what it lacks, and the
	/// notice stays on the page after the toast has gone.
	function announce(short: CloudExportShortfall | null, count: number | undefined) {
		shortfall = short;
		if (short) {
			showToast(
				short.count < short.total
					? m('settingsAccount.exportPartialReady', { count: short.count, total: short.total })
					: m('settingsAccount.exportMissingFilesNotice'),
				'info',
			);
		} else {
			showToast(m('settingsAccount.exportReady', { count: count ?? 0 }), 'success');
		}
	}

	function onReady(ready: CloudExportJob) {
		shortfall = cloudExportShortfall(ready);
		size = null;
		const url = ready.url;
		if (!url) return;
		fetch(url, { method: 'HEAD' })
			.then((res) => {
				if (job?.url === url) size = res.ok ? contentLength(res.headers.get('content-length')) : null;
			})
			.catch(() => {});
	}

	function clearPoll() {
		if (pollTimer !== null) {
			clearTimeout(pollTimer);
			pollTimer = null;
		}
	}

	/// Backs off from 2 s to 15 s while it builds; once ready, reads again at
	/// half the signed link's life, so the link on screen never expires.
	function schedulePoll(attempt: number) {
		clearPoll();
		const current = job;
		if (!current) return;
		let delay: number;
		if (isCloudExportJobActive(current.status)) delay = cloudExportPollDelayMs(attempt);
		else if (current.status === 'ready') delay = Math.max(((current.expires_in ?? 600) * 1000) / 2, 30_000);
		else return;
		pollTimer = setTimeout(() => void readJob(attempt + 1), delay);
	}

	async function readJob(attempt: number) {
		pollTimer = null;
		let next: CloudExportJob;
		try {
			next = await fetchCloudExportJob();
		} catch {
			pollFailures += 1;
			if (pollFailures >= 5) {
				statusUnreadable = true;
				return;
			}
			schedulePoll(attempt);
			return;
		}
		pollFailures = 0;
		statusUnreadable = false;
		const wasBuilding = job !== null && isCloudExportJobActive(job.status);
		job = next;
		if (next.status === 'ready' && (wasBuilding || size === null)) onReady(next);
		// No window.open: this runs on a timer, not a tap, so a popup would be
		// blocked. The ready card has the link.
		if (wasBuilding && next.status === 'ready') announce(cloudExportShortfall(next), next.count);
		schedulePoll(attempt);
	}

	async function share() {
		const url = job?.url;
		if (!url) return;
		try {
			await navigator.share({ title: m('dataDownload.title'), url });
		} catch {
			// Dismissed, or the browser refused: nothing to report.
		}
	}

	async function handleExportJson() {
		if (busy) return;
		exportingJson = true;
		failed = null;
		try {
			const runs = (await fetchAllRunRows()).map(({ user_id: _uid, ...rest }) => rest);
			downloadFile(JSON.stringify(runs, null, 2), exportFileName('runs', 'json'), 'application/json');
		} catch (e) {
			failed = { request: { kind: 'json' }, reason: errorCopy(e, m, 'settingsAccount.exportFailed') };
		} finally {
			exportingJson = false;
		}
	}

	async function handleBackup() {
		if (busy) return;
		backingUp = true;
		failed = null;
		backupProgress = null;
		backupShortfall = null;
		try {
			const archive = await createBackup((p) => (backupProgress = p));
			// The download says what the manifest says, because nobody reads a
			// manifest before trusting a backup.
			backupShortfall = gradeBackupShortfall(archive);
			const url = URL.createObjectURL(archive.blob);
			const a = document.createElement('a');
			a.href = url;
			a.download = exportFileName('full-backup', 'zip');
			document.body.appendChild(a);
			a.click();
			a.remove();
			URL.revokeObjectURL(url);
		} catch (e) {
			failed = { request: { kind: 'backup' }, reason: errorCopy(e, m, 'settingsAccount.backupFailed') };
		} finally {
			backingUp = false;
			backupProgress = null;
		}
	}

	const keptUntil = $derived(job?.status === 'ready' ? exportKeptUntil(job.finished_at) : null);

	function askAgain() {
		const refusedFormat = failed?.request.kind === 'server' ? failed.request.format : null;
		return requestExport(downloadAgainFormat(job, refusedFormat), true);
	}

	function run(request: DownloadRequest) {
		if (request.kind === 'list') return handleExportCsv();
		if (request.kind === 'json') return handleExportJson();
		if (request.kind === 'backup') return handleBackup();
		return requestExport(request.format, true);
	}

	function tryAgain() {
		if (busy) return;
		const again = retryRequest(failed, job, busy);
		if (again) return run(again);
	}

	function tryAgainOnCard() {
		if (busy) return;
		const again = cardRetryRequest(failed, job, busy);
		if (again) return run(again);
	}

	const AFTER_ASKING = [
		'[data-testid="download-failure-retry"]',
		'[data-testid="export-job-retry"]',
		'[data-testid="export-job-state"]',
		'[data-testid="download-my-data-button"]',
	];
	const AFTER_OTHER_FORMAT = ['[data-testid="other-format-retry"]', '[data-testid="other-formats"] summary'];
</script>

<div class="page">
	<PageHeader kicker={m('shell.settings')} title={m('dataDownload.title')} subtitle={m('dataDownload.subtitle')} />

	<section class="card" data-testid="download-my-data">
		<fieldset class="choices" disabled={busy}>
			<legend class="sr-only">{m('dataDownload.title')}</legend>
			<label class={['choice', { selected: choice === 'everything' }]}>
				<input type="radio" name="what" value="everything" bind:group={choice} data-testid="download-everything" />
				<span class="choice-text">
					<strong>{m('dataDownload.everything')}</strong>
					<span>{m('dataDownload.everythingHint')}</span>
				</span>
			</label>
			<label class={['choice', { selected: choice === 'list' }]}>
				<input type="radio" name="what" value="list" bind:group={choice} data-testid="download-list" />
				<span class="choice-text">
					<strong>{m('dataDownload.list')}</strong>
					<span>{m('dataDownload.listHint')}</span>
				</span>
			</label>
		</fieldset>
		<button
			class={[
				'btn',
				{ 'btn-primary': primary === 'download', 'btn-outline': primary !== 'download' },
			]}
			onclick={download}
			aria-disabled={busy}
			data-testid="download-my-data-button"
		>
			<span class="material-symbols">download</span>
			{starting ? m('settingsAccount.exporting') : m('dataDownload.download')}
		</button>
	</section>

	<!-- Mounted before any message: a live region that arrives with its first
	     message announces nothing (decisions § 736). -->
	<div aria-live="polite" data-testid="download-live">
	{#if screen.kind !== 'idle'}
		<section class="card" data-testid="export-job-state" data-state={screen.kind}>
			{#if screen.kind === 'gettingReady'}
				<SectionHeader id="download-preparing" label={runCount === null
					? m('dataDownload.gettingReadyUncounted')
					: m('dataDownload.gettingReady', { count: runCount })} />
				<p class="desc">{m('dataDownload.gettingReadyHint')}</p>
			{:else if screen.kind === 'ready'}
				<SectionHeader id="download-ready" label={m('dataDownload.ready')} />
				<p class="desc">
					{#if size !== null}{m('dataDownload.size', { size: formatExportSize(size, activeFormatLocale()) })}{/if}
					{#if size !== null && keptUntil}<span aria-hidden="true"> · </span>{/if}
					{#if keptUntil}{m('dataDownload.keptUntil', { date: formatDate(keptUntil.toISOString()) })}{/if}
				</p>
				<div class="btn-row">
					<a class="btn btn-primary" href={screen.url} target="_blank" rel="noopener" data-testid="export-job-download">
						<span class="material-symbols">download</span>
						{m('dataDownload.saveComputer')}
					</a>
					{#if canShare}
						<button class="btn btn-outline" onclick={share} data-testid="export-job-share">
							<span class="material-symbols">share</span>
							{m('dataDownload.share')}
						</button>
					{/if}
					<button class="btn btn-outline" data-testid="export-job-fresh" onclick={handsFocus(askAgain, AFTER_ASKING)}>
						<span class="material-symbols">refresh</span>
						{m('dataDownload.makeNew')}
					</button>
				</div>
				{#if screen.everything}
					<h3 class="inside-heading">{m('dataDownload.insideHeading')}</h3>
					<ul class="inside">
						<li>{m('dataDownload.insideStart')}</li>
						<li>{m('dataDownload.insideList')}</li>
						<li>
							<details data-testid="strava-steps">
								<summary>{m('dataDownload.insideGpx')}</summary>
								<ol>
									<li>{m('dataDownload.stravaStep1')}</li>
									<li>{m('dataDownload.stravaStep2')}</li>
									<li>{m('dataDownload.stravaStep3', { count: STRAVA_FILES_PER_UPLOAD })}</li>
								</ol>
							</details>
						</li>
						<li>{m('dataDownload.insideCopy')}</li>
					</ul>
				{/if}
			{:else if screen.kind === 'expired'}
				<p class="desc" data-testid="export-job-expired">{m('dataDownload.expired')}</p>
				<button class="btn btn-outline" onclick={handsFocus(askAgain, AFTER_ASKING)} data-testid="export-job-fresh">{m('dataDownload.makeNew')}</button>
			{:else}
				<p class="desc" data-testid="export-job-failed">
					{screen.why === 'not_started' && refusal !== null
						? m('settingsAccount.exportFailed', { error: refusal })
						: screen.why === 'too_large'
							? m('settingsAccount.exportTooLargeNotice')
							: screen.why === 'stalled'
								? m('settingsAccount.exportStalledNotice')
								: m('dataDownload.failed')}
				</p>
				<button class="btn btn-primary" onclick={handsFocus(tryAgainOnCard, AFTER_ASKING)} aria-disabled={busy} data-testid="export-job-retry">
					{m('dataDownload.tryAgain')}
				</button>
			{/if}
		</section>
	{/if}
	{#if failed !== null && failedAt === 'line'}
		<div class="warn-text notice-row" data-testid={failed.request.kind === 'list' ? 'list-export-failed' : 'export-refused'}>
			<span>{m('settingsAccount.exportFailed', { error: failed.reason })}</span>
			<button class="btn btn-outline btn-sm" onclick={handsFocus(tryAgain, AFTER_ASKING)} aria-disabled={busy} data-testid="download-failure-retry">
				{m('dataDownload.tryAgain')}
			</button>
		</div>
	{/if}
	{#if shortfall}
		<p class="warn-text" data-testid="export-shortfall">
			{shortfall.count < shortfall.total
				? m('settingsAccount.exportPartialNotice', { count: shortfall.count, total: shortfall.total })
				: m('settingsAccount.exportMissingFilesNotice')}
		</p>
	{/if}
	{#if statusUnreadable}
		<p class="warn-text" data-testid="export-status-unreadable">{m('settingsAccount.exportStatusUnavailable')}</p>
	{/if}
	</div>

	<details class="card other-formats" data-testid="other-formats">
		<summary>{m('dataDownload.otherFormats')}</summary>
		<p class="desc">{m('settingsAccount.backupDesc')}</p>
		<p class="desc" data-testid="other-formats-restore">{m('dataDownload.otherFormatsRestore')}</p>
		<div class="btn-row">
			<button class="btn btn-outline" onclick={handleBackup} aria-disabled={busy}>
				<span class="material-symbols">archive</span>
				{backingUp
					? backupProgress
						? m(transferStageKey(backupProgress.stage))
						: m('settingsAccount.backingUp')
					: m('settingsAccount.downloadBackup')}
			</button>
			<button class="btn btn-outline" onclick={handleExportJson} aria-disabled={busy}>
				<span class="material-symbols">code</span>
				{exportingJson ? m('settingsAccount.exporting') : m('settingsAccount.exportJson')}
			</button>
			<button class="btn btn-outline" onclick={() => (busy ? undefined : requestExport('gpx'))} aria-disabled={busy} title={m('settingsAccount.cloudExportTitle')}>
				<span class="material-symbols">cloud_download</span>
				{exportingGpx || (building && job?.format === 'gpx') ? m('settingsAccount.buildingZip') : m('settingsAccount.cloudExport')}
			</button>
		</div>
		<div aria-live="polite" data-testid="other-formats-live">
		{#if failed !== null && failedAt === 'otherFormats'}
			<div class="warn-text notice-row" data-testid="other-format-failed" data-format={failed.request.kind}>
				<span>
					{failed.request.kind === 'backup'
						? m('settingsAccount.backupFailed', { error: failed.reason })
						: m('settingsAccount.exportFailed', { error: failed.reason })}
				</span>
				<button class="btn btn-outline btn-sm" onclick={handsFocus(tryAgain, AFTER_OTHER_FORMAT)} aria-disabled={busy} data-testid="other-format-retry">
					{m('dataDownload.tryAgain')}
				</button>
			</div>
		{/if}
		{#if backupShortfall}
			<p class="warn-text" data-testid="backup-shortfall">
				{#if backupShortfall.missingTracks > 0}
					{m('settingsAccount.backupPartialNotice', { missing: backupShortfall.missingTracks, wanted: backupShortfall.wantedTracks })}
				{/if}
				{#if backupShortfall.sections.length > 0}
					{m('settingsAccount.backupPartialSections', { sections: formatList(backupShortfall.sections, 'plain') })}
				{/if}
			</p>
		{/if}
		</div>
	</details>
</div>

<style>
	.card { background: var(--color-surface); border: 1px solid var(--color-border); border-radius: var(--radius-lg); padding: var(--space-lg); margin-bottom: var(--space-xl); }
	.page { padding: var(--page-padding-y) var(--page-padding-x); max-width: calc(720px + 2 * var(--page-padding-x)); }
	.choices { border: 0; padding: 0; margin: 0 0 var(--space-md); display: grid; gap: var(--space-sm); }
	.choice {
		display: flex;
		gap: var(--space-sm);
		align-items: flex-start;
		padding: var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		cursor: pointer;
	}
	.choice.selected { border-color: var(--color-primary); }
	.choice input { margin-top: 0.2rem; }
	.choice-text { display: grid; gap: 0.2rem; }
	.choice-text span { font-size: 0.85rem; color: var(--color-text-secondary); line-height: 1.4; }
	.desc { font-size: 0.85rem; color: var(--color-text-secondary); margin: 0 0 var(--space-md); line-height: 1.5; }
	.btn-row { display: flex; gap: var(--space-sm); flex-wrap: wrap; }
	.inside-heading { font-size: 0.95rem; margin: var(--space-lg) 0 var(--space-sm); }
	.inside { margin: 0; padding-inline-start: 1.2rem; display: grid; gap: 0.35rem; font-size: 0.9rem; }
	.inside ol { margin: var(--space-sm) 0 0; padding-inline-start: 1.2rem; display: grid; gap: 0.25rem; }
	.inside summary { cursor: pointer; text-decoration: underline; }
	.other-formats summary { cursor: pointer; font-weight: 600; margin-bottom: var(--space-sm); }
	.warn-text { color: var(--color-warning-text); font-size: 0.85rem; margin-top: var(--space-sm); }
	.notice-row { display: flex; gap: var(--space-sm); align-items: center; flex-wrap: wrap; margin-bottom: var(--space-md); }
	@media (max-width: 20rem) {
		.card { padding: var(--space-md); }
		.card .btn { max-width: 100%; padding-inline: var(--space-sm); }
		.choices { grid-template-columns: minmax(0, 1fr); overflow-wrap: anywhere; }
		.choice { padding: var(--space-sm); }
	}
</style>
