<script lang="ts">
	/// The runs an import left on the account without their map, which can be
	/// tried again and which cannot, those given one others can see, and those that
	/// kept a short one because others can.
	import { m } from '#lib/i18n/store.svelte.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { activeFormatLocale } from '#lib/format/time.ts';
	import type { ImportFailureLog } from '#lib/integrations/import_failures.ts';
	import type { MapReport } from '#lib/integrations/import_maps.ts';

	interface Props {
		report: MapReport;
		/// Runs whose own file in the archive could not be read.
		unreadable?: ImportFailureLog;
		testid: string;
	}

	const { report, unreadable, testid }: Props = $props();

	const missing = $derived(logged(report.missingMaps));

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
		<p class="owed" data-testid="{testid}-{name}">{m(message, { count: logged(log) })}</p>
		<details data-testid="{testid}-{name}-list">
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

{#if report.shownMaps > 0}
	<p data-testid="{testid}-shown-maps">
		{m('settingsIntegrations.importShownMaps', { count: report.shownMaps })}
	</p>
{/if}
{#if missing > 0}
	<p class="owed" data-testid="{testid}-missing-maps">
		{m('settingsIntegrations.stravaResultMissingMaps', { count: missing })}
	</p>
{/if}
{#if unreadable}
	{@render mapless(unreadable, 'settingsIntegrations.stravaResultUnreadableMaps', 'unreadable-maps')}
{/if}
{@render mapless(report.tooLargeMaps, 'settingsIntegrations.stravaResultTooLargeMaps', 'too-large-maps')}
{@render mapless(report.unfitMaps, 'settingsIntegrations.importUnfitMaps', 'unfit-maps')}
{@render mapless(report.sharedMaps, 'settingsIntegrations.importSharedMaps', 'shared-maps')}

<style>
	p {
		margin: 0;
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
</style>
