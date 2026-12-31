<script lang="ts">
	import { onMount, type Snippet } from 'svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import { amIAdmin } from '#lib/core/data.ts';
	import { errorCopy } from '#lib/i18n/error_copy.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	// Decides what an /admin page draws (decisions § 3460). `children` is drawn
	// on an answer of yes and in no other state. Chrome only: every admin RPC
	// refuses a non-admin at the database.
	interface Props {
		title: string;
		refusedTitle: string;
		refusedHint: string;
		refusedTestid: string;
		/// The page's first reads, waited for before the page is drawn. They
		/// tell their own failures.
		onadmin: () => Promise<unknown> | void;
		children: Snippet;
	}
	let { title, refusedTitle, refusedHint, refusedTestid, onadmin, children }: Props = $props();

	let access = $state<'checking' | 'admin' | 'refused' | 'failed'>('checking');
	let failure = $state('');

	async function check() {
		access = 'checking';
		await auth.ready();
		let admin = false;
		try {
			admin = auth.user !== null && (await amIAdmin());
		} catch (e) {
			failure = errorCopy(e, m, 'AdminGate: failure');
			access = 'failed';
			return;
		}
		if (admin) await onadmin();
		access = admin ? 'admin' : 'refused';
	}

	onMount(() => void check());
</script>

<div class="live-region" role="status">
	{#if access === 'checking'}
		<p class="checking">{m('admin.reports.loading')}</p>
	{/if}
</div>
{#if access === 'admin'}
	{@render children()}
{:else if access === 'refused'}
	<div class="card-elevated refused" data-testid={refusedTestid}>
		<PageHeader flush title={refusedTitle} subtitle={refusedHint} />
	</div>
{:else if access === 'failed'}
	<PageHeader flush {title} />
	<EmptyState
		icon="error"
		tone="danger"
		title={m('admin.accessCheckFailed')}
		text={failure}
		role="alert"
		data-testid="admin-access-error"
	>
		{#snippet actions()}
			<button
				type="button"
				class="btn btn-outline"
				onclick={handsFocus(check, ['[data-testid="admin-access-retry"]', 'h1'])}
				data-testid="admin-access-retry"
			>
				{m('admin.reports.retry')}
			</button>
		{/snippet}
	</EmptyState>
{/if}

<style>
	.refused {
		padding: var(--space-xl);
	}
	.checking {
		color: var(--color-text-secondary);
	}
</style>
