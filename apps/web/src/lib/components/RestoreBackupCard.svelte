<script lang="ts">
	/// Restore a copy of an account: the archive "Download my data" saves, or
	/// a full backup from either app. Lives with the other ways of bringing
	/// runs in, on Settings > Import runs (issue #1638, decisions § 3083).
	import { auth } from '#lib/stores/auth.svelte.ts';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import RunsInTrashNote from '#lib/components/RunsInTrashNote.svelte';
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import { restoreBackup, type RestoreProgress, type RestoreResult } from '#lib/backup/backup.ts';
	import { isBackupFromAnotherAccount } from '#lib/backup/backup_reader.ts';
	import { transferStageKey } from '#lib/backup/stage_labels.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { formatList } from '#lib/i18n/list_format.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';

	let restoring = $state(false);
	let restoreProgress = $state<RestoreProgress | null>(null);
	let restoreResult = $state<RestoreResult | null>(null);
	let restoreError = $state<string | null>(null);
	let restoreFileInput: HTMLInputElement;
	let showRestoreConfirm = $state(false);
	let pendingRestoreFile = $state<File | null>(null);
	let restoreIsCopy = $state(false);

	async function handleRestoreFile(e: Event) {
		const input = e.currentTarget as HTMLInputElement;
		const file = input.files?.[0];
		if (!file) return;
		pendingRestoreFile = file;
		// Read for the question only. A file that cannot be read is refused,
		// with its reason, by the restore itself.
		restoreIsCopy = await isBackupFromAnotherAccount(file, auth.user?.id ?? '').catch(() => false);
		showRestoreConfirm = true;
	}

	async function confirmRestore() {
		showRestoreConfirm = false;
		const file = pendingRestoreFile;
		pendingRestoreFile = null;
		if (!file) return;
		restoring = true;
		restoreProgress = null;
		restoreResult = null;
		restoreError = null;
		try {
			restoreResult = await restoreBackup(file, { onProgress: (p) => (restoreProgress = p) });
		} catch (err) {
			restoreError = errorCopy(err, m, 'settings/integrations: restoreError');
		} finally {
			restoring = false;
			restoreProgress = null;
			restoreFileInput.value = '';
		}
	}

	function cancelRestore() {
		showRestoreConfirm = false;
		pendingRestoreFile = null;
		restoreFileInput.value = '';
	}
</script>

<section class="card" id="restore" data-testid="restore-card">
	<SectionHeader id="restore-heading" label={m('settingsAccount.restoreHeading')} />
	<p class="desc">{m('settingsAccount.restoreDesc')}</p>
	<button class="btn btn-outline" onclick={() => (restoring ? undefined : restoreFileInput.click())} aria-disabled={restoring}>
		<span class="material-symbols">unarchive</span>
		{restoring
			? restoreProgress
				? m(transferStageKey(restoreProgress.stage))
				: m('settingsAccount.restoring')
			: m('settingsAccount.restoreBackup')}
	</button>
	<input bind:this={restoreFileInput} type="file" accept=".zip" onchange={handleRestoreFile} style="display: none" />
	<div class="live-region" role="status">
		{#if restoreResult?.archiveIncomplete}
			<p class="warn-text" data-testid="restore-incomplete-archive">
				{restoreResult.archiveIncompleteSections.length > 0
					? m('settingsAccount.restoreArchiveIncomplete', {
							sections: formatList(restoreResult.archiveIncompleteSections, 'plain'),
						})
					: m('settingsAccount.restoreArchiveIncompleteUnnamed')}
			</p>
		{/if}
		{#if restoreResult}
			<p class="ok-text">
				{m('settingsAccount.restoreResult', { runs: restoreResult.runsImported, tracks: restoreResult.tracksUploaded, routes: restoreResult.routesImported })}
				{#if restoreResult.gymWorkoutsImported + restoreResult.foodLogImported > 0}<br />{m('settingsAccount.restoreLogsResult', { gym: restoreResult.gymWorkoutsImported, food: restoreResult.foodLogImported })}{/if}
				{#if restoreResult.runsAlreadyHere > 0}<br />{m('settingsAccount.restoreAlreadyHere', { n: restoreResult.runsAlreadyHere })}{/if}
				{#if restoreResult.runsGoneOnStrava > 0}<br />{m('settingsAccount.restoreGoneOnStrava', { n: restoreResult.runsGoneOnStrava })}{/if}
				{#if restoreResult.warnings.length > 0}<br /><small>{m('settingsAccount.restoreWarnings', { n: restoreResult.warnings.length })}</small>{/if}
			</p>
			<RunsInTrashNote count={restoreResult.runsInTrash} />
		{/if}
	</div>
	{#if restoreError !== null}<p class="error-text" role="alert">{m('settingsAccount.restoreFailed', { error: restoreError })}</p>{/if}
</section>

<ConfirmDialog
	open={showRestoreConfirm}
	title={m('settingsAccount.restoreConfirmTitle')}
	message={[
		m('settingsAccount.restoreConfirmMessage', { file: pendingRestoreFile?.name ?? '' }),
		...(restoreIsCopy ? [m('settingsAccount.restoreConfirmCopy')] : []),
	].join(' ')}
	confirmLabel={m('settingsAccount.restoreConfirmLabel')}
	onconfirm={confirmRestore}
	oncancel={cancelRestore}
	danger
/>

<style>
	.card { background: var(--color-surface); border: 1px solid var(--color-border); border-radius: var(--radius-lg); padding: var(--space-lg); margin-bottom: var(--space-xl); }
	.desc {
		font-size: 0.85rem;
		color: var(--color-text-secondary);
		margin: 0 0 var(--space-md);
		line-height: 1.5;
	}
	.error-text { color: var(--color-danger-text); font-size: 0.85rem; margin-top: var(--space-sm); }
	.ok-text { color: var(--color-success-text); font-size: 0.85rem; margin-top: var(--space-sm); }
	.warn-text { color: var(--color-warning-text); font-size: 0.85rem; margin-top: var(--space-sm); }
</style>
