<script lang="ts" module>
	import { amIAdmin } from '#lib/core/data.ts';
	import { adminCheckCache } from '#lib/parks/admin_effort_link.ts';

	/// Shared by every instance, so a board of rows reads `am_i_admin` once.
	const isAdminFor = adminCheckCache(amIAdmin);
</script>

<script lang="ts">
	// An admin-only way from a catalogue time to its exclude / restore panel
	// on /admin/reports (issue #1455, decisions § 2630). Hidden for everyone
	// else; the admin RPCs refuse a non-admin regardless.
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { adminEffortHref } from '#lib/parks/admin_effort_link.ts';

	interface Props {
		effortId: string;
	}
	let { effortId }: Props = $props();

	let isAdmin = $state(false);
	$effect(() => {
		const userId = auth.user?.id ?? null;
		let live = true;
		void isAdminFor(userId).then((v) => {
			if (live) isAdmin = v;
		});
		return () => {
			live = false;
		};
	});
</script>

{#if isAdmin}
	<a
		class="admin-effort-link"
		href={adminEffortHref(effortId)}
		aria-label={m('admin.reports.effort.reviewLink')}
		title={m('admin.reports.effort.reviewLink')}
		data-testid="admin-effort-link"
	>
		<span class="material-symbols" aria-hidden="true">shield_person</span>
	</a>
{/if}

<style>
	.admin-effort-link {
		display: inline-flex;
		align-items: center;
		justify-content: center;
		min-width: 2.75rem;
		min-height: 2.75rem;
		border-radius: 999px;
		color: var(--color-text-secondary);
		text-decoration: none;
		flex-shrink: 0;
	}
	.admin-effort-link:hover,
	.admin-effort-link:focus-visible {
		background: var(--color-bg-tertiary);
		color: var(--color-text);
	}
	.material-symbols {
		font-family: 'Material Symbols Outlined', system-ui;
		font-size: 1.1rem;
	}
</style>
