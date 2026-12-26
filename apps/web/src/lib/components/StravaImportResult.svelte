<script lang="ts">
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import { leftOutTotal, type StravaZipProgress } from '#lib/integrations/strava-zip.ts';
	import { STRAVA_LEFT_OUT_KINDS } from '#lib/integrations/strava_activity_kind.ts';
	import type { ImportFailureLog } from '#lib/integrations/import_failures.ts';
	import HealthConsentNotice from './HealthConsentNotice.svelte';
	import ImportFailureReport from './ImportFailureReport.svelte';
	import RunsInTrashNote from './RunsInTrashNote.svelte';

	interface Props {
		result: StravaZipProgress;
		ondismiss: () => void;
	}

	const { result, ondismiss }: Props = $props();

	const leftOut = $derived(STRAVA_LEFT_OUT_KINDS.filter((k) => (result.leftOut[k] ?? 0) > 0));
	const missingMaps = $derived(logged(result.missingMaps));
	const missingPhotos = $derived(logged(result.missingPhotos));

	function logged(log: ImportFailureLog): number {
		return log.items.length + log.truncated;
	}

	function day(iso: string): string {
		return new Date(iso).toLocaleDateString(activeFormatLocale(), {
			year: 'numeric',
			month: 'short',
			day: 'numeric',
		});
	}
</script>

{#snippet mapless(log: ImportFailureLog, message: MessageKey, name: string)}
	{#if logged(log) > 0}
		<p class="owed" data-testid="strava-import-{name}">{m(message, { count: logged(log) })}</p>
		<details data-testid="strava-import-{name}-list">
			<summary>{m('settingsIntegrations.stravaResultUnreadableMapsShow')}</summary>
			<ul class="items">
				{#each log.items as run, i (i)}
					<li>
						<span class="item-name">{run.name}</span>
						<span class="note">{run.startedAt ? day(run.startedAt) : m('importFailures.noDate')}</span>
					</li>
				{/each}
			</ul>
			{#if log.truncated > 0}
				<p class="note">
					{m('settingsIntegrations.stravaResultUnreadableMapsMore', { count: log.truncated })}
				</p>
			{/if}
		</details>
	{/if}
{/snippet}

<section class="import-result" data-testid="strava-import-result">
	<h3 role="status">{m('settingsIntegrations.stravaResultTitle')}</h3>
	<ul class="counts">
		<li>{m('settingsIntegrations.stravaResultAdded', { count: result.imported })}</li>
		{#if result.skipped > 0}
			<li>{m('settingsIntegrations.stravaResultHere', { count: result.skipped })}</li>
		{/if}
		{#if result.filledMaps > 0}
			<li>{m('settingsIntegrations.stravaResultFilledMaps', { count: result.filledMaps })}</li>
		{/if}
		{#if result.filledPhotos > 0}
			<li>{m('settingsIntegrations.stravaResultFilledPhotos', { count: result.filledPhotos })}</li>
		{/if}
		{#if leftOut.length > 0}
			<li data-testid="strava-import-left-out">
				{m('settingsIntegrations.stravaResultLeftOut', { count: leftOutTotal(result) })}
				<ul class="kinds">
					{#each leftOut as kind (kind)}
						<li>
							<span>{m(`settingsIntegrations.stravaKind.${kind}` as MessageKey)}</span>
							<span class="kind-count">{result.leftOut[kind]}</span>
						</li>
					{/each}
				</ul>
				<span class="note">{m('settingsIntegrations.stravaResultLeftOutNote')}</span>
			</li>
		{/if}
		{#if result.lostPhotos > 0}
			<li>{m('settingsIntegrations.stravaResultLostPhotos', { count: result.lostPhotos })}</li>
		{/if}
		{#if result.droppedPhotos > 0}
			<li>{m('settingsIntegrations.stravaZipImportDroppedPhotos', { photos: result.droppedPhotos })}</li>
		{/if}
	</ul>
	{#if result.firstStart && result.lastStart}
		<p class="note">
			{m('settingsIntegrations.stravaResultDates', {
				from: day(result.firstStart),
				to: day(result.lastStart),
			})}
		</p>
	{/if}
	<RunsInTrashNote count={result.trashed} />
	{#if missingMaps > 0}
		<p class="owed" data-testid="strava-import-missing-maps">
			{m('settingsIntegrations.stravaResultMissingMaps', { count: missingMaps })}
		</p>
	{/if}
	{@render mapless(result.unreadableMaps, 'settingsIntegrations.stravaResultUnreadableMaps', 'unreadable-maps')}
	{@render mapless(result.tooLargeMaps, 'settingsIntegrations.stravaResultTooLargeMaps', 'too-large-maps')}
	{#if missingPhotos > 0}
		<p class="owed">{m('settingsIntegrations.stravaResultMissingPhotos', { count: missingPhotos })}</p>
	{/if}
	{#if result.imported > 0}
		<p class="note">{m('settingsIntegrations.stravaResultPrivate')}</p>
	{/if}
	{#if result.droppedHeartRate > 0}
		<HealthConsentNotice
			testid="strava-zip-hr-dropped"
			message={m('healthConsent.importHeartRateDropped', { count: result.droppedHeartRate })}
		/>
	{/if}
	{#if logged(result.failures) > 0}
		<ImportFailureReport log={result.failures} provider="strava" />
	{/if}
	<div class="actions">
		<a class="btn btn-primary btn-sm" href="/runs">{m('settingsIntegrations.stravaResultViewRuns')}</a>
		<button type="button" class="btn btn-outline btn-sm" onclick={handsFocus(ondismiss)}>
			{m('importFailures.dismiss')}
		</button>
	</div>
</section>

<style>
	.import-result {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		margin-top: var(--space-md);
		padding: var(--space-md);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		font-size: 0.85rem;
	}
	h3 {
		margin: 0;
		font-size: 0.95rem;
		font-weight: 600;
	}
	p {
		margin: 0;
	}
	.counts {
		margin: 0;
		padding-inline-start: 1.1rem;
	}
	.kinds {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-xs);
		margin: var(--space-xs) 0;
		padding: 0;
		list-style: none;
	}
	.kinds li {
		display: flex;
		gap: 0.35rem;
		padding: 0.15rem 0.5rem;
		border-radius: 999px;
		background: var(--color-fill-subtle);
		font-size: 0.75rem;
	}
	.kind-count {
		font-variant-numeric: tabular-nums;
		font-weight: 600;
	}
	.note {
		color: var(--color-text-secondary);
	}
	.owed {
		color: var(--color-warning-text);
		font-weight: 600;
	}
	summary {
		cursor: pointer;
		color: var(--color-text-secondary);
	}
	.items {
		max-height: 18rem;
		overflow-y: auto;
		margin: var(--space-xs) 0 0;
		padding: 0;
		list-style: none;
	}
	.items li {
		display: flex;
		flex-direction: column;
		gap: 0.1rem;
		padding: 0.4rem 0;
		border-top: 1px solid var(--color-border);
	}
	.item-name {
		font-weight: 500;
		overflow-wrap: anywhere;
	}
	.actions {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
</style>
