<script lang="ts">
	/// Recently deleted (issue #1684 P3.7, decisions § 3213): what the runner
	/// deleted in the last 28 days, to restore or to delete for good. The
	/// Account page links here only while the `recently_deleted` switch is on;
	/// opened by its address before then, it says it is not available.
	import { onMount, tick } from 'svelte';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import ListCard from '#lib/components/ListCard.svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import { formatDate } from '#lib/format/time.ts';
	import { errorCopy, errorCopyKey, loadFailedKey } from '#lib/i18n/error_copy.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import {
		daysLeft,
		isRecentlyDeletedOff,
		rowAfterRemoval,
		type DeletedItem,
	} from '#lib/settings/recently_deleted.ts';
	import { DELETED_ITEM_KIND_KEYS, RESTORE_RESULTS } from '#lib/settings/recently_deleted_copy.ts';
	import { deleteForGood, fetchDeletedItems, restoreDeletedItem } from '#lib/settings/recently_deleted_api.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';

	let view = $state<'loading' | 'off' | 'failed' | 'ready'>('loading');
	let why = $state<MessageKey>('recentlyDeleted.loadFailed');
	let items = $state<DeletedItem[]>([]);
	let before = $state<string | null>(null);
	let loadingMore = $state(false);
	let moreError = $state<string | null>(null);
	/// The row being restored or deleted. One write or page read at a time, so
	/// a press cannot act on a list that is about to change.
	let busy = $state<string | null>(null);
	let problem = $state<{ key: string; text: string } | null>(null);
	let confirming = $state<DeletedItem | null>(null);
	let content = $state<HTMLDivElement>();
	let now = $state(Date.now());

	async function load() {
		view = 'loading';
		moreError = null;
		problem = null;
		try {
			const page = await fetchDeletedItems(null);
			now = Date.now();
			items = page.items;
			before = page.before;
			view = 'ready';
		} catch (e) {
			if (isRecentlyDeletedOff(e)) {
				view = 'off';
				return;
			}
			console.error('recently deleted: load failed', e);
			why = loadFailedKey(e, 'recentlyDeleted.loadFailed');
			view = 'failed';
		}
	}

	onMount(load);

	async function loadMore() {
		if (loadingMore || busy !== null || before === null) return;
		loadingMore = true;
		moreError = null;
		try {
			const page = await fetchDeletedItems(before);
			const shown = new Set(items.map((i) => i.key));
			const added = page.items.filter((i) => !shown.has(i.key));
			items = [...items, ...added];
			before = page.before;
			loadingMore = false;
			if (added.length > 0) await focusRow(added[0].key);
		} catch (e) {
			if (isRecentlyDeletedOff(e)) view = 'off';
			else moreError = failure(e, m('recentlyDeleted.loadMoreFailed'));
		} finally {
			loadingMore = false;
		}
	}

	function kindOf(item: DeletedItem): string {
		return m(DELETED_ITEM_KIND_KEYS[item.kind]);
	}

	/// Runs carry their day: most have no name, and a bulk delete puts many
	/// here at once.
	function kindLine(item: DeletedItem): string {
		return item.kind === 'run' && item.itemDate
			? `${kindOf(item)} · ${formatDate(item.itemDate)}`
			: kindOf(item);
	}

	function nameOf(item: DeletedItem): string {
		return item.name ?? kindLine(item);
	}

	/// Being offline has a remedy of its own; any other failure says what did
	/// not happen.
	function failure(e: unknown, said: string): string {
		const copy = errorCopy(e, m, 'recently deleted');
		return errorCopyKey(e) === 'errorCopy.offline' ? copy : said;
	}

	async function focusRow(key: string | null) {
		await tick();
		const button = key ? document.getElementById(`restore-${key}`) : null;
		(button ?? content)?.focus();
	}

	/// Drops the row and puts focus where it was in the list. A list emptied
	/// while the server has more reads the next page instead of saying there
	/// is nothing.
	async function remove(item: DeletedItem) {
		const next = rowAfterRemoval(
			items.map((i) => i.key),
			item.key,
		);
		items = items.filter((i) => i.key !== item.key);
		if (items.length === 0 && before !== null) await load();
		await focusRow(next);
	}

	/// Null when the call failed; the row then says why.
	async function send<T>(
		item: DeletedItem,
		call: (item: DeletedItem) => Promise<T>,
		failedKey: 'recentlyDeleted.restoreFailed' | 'recentlyDeleted.deleteFailed',
	): Promise<T | null> {
		busy = item.key;
		problem = null;
		try {
			return await call(item);
		} catch (e) {
			if (isRecentlyDeletedOff(e)) view = 'off';
			else problem = { key: item.key, text: failure(e, m(failedKey, { name: nameOf(item) })) };
			return null;
		} finally {
			busy = null;
			confirming = null;
		}
	}

	function askDelete(item: DeletedItem) {
		if (busy !== null || loadingMore) return;
		confirming = item;
	}

	async function restore(item: DeletedItem) {
		if (busy !== null || loadingMore) return;
		const answer = await send(item, restoreDeletedItem, 'recentlyDeleted.restoreFailed');
		if (answer === null) return focusRow(item.key);
		const result = RESTORE_RESULTS[answer];
		if (!result.leaves) {
			problem = { key: item.key, text: m(result.key, { name: nameOf(item) }) };
			return focusRow(item.key);
		}
		const said = m(result.key, { name: nameOf(item) });
		const back = answer === 'restored' || answer === 'already_restored';
		showToast(back && item.goneOnStrava ? `${said} ${m('recentlyDeleted.goneOnStrava')}` : said, result.tone);
		await remove(item);
	}

	async function confirmDelete() {
		const item = confirming;
		if (!item || busy) return;
		const deleted = await send(item, deleteForGood, 'recentlyDeleted.deleteFailed');
		// The dialog hands focus back to the row's button as it closes, so this
		// waits for that before moving it on.
		await tick();
		if (deleted === null) return focusRow(item.key);
		showToast(
			m(deleted ? 'recentlyDeleted.deletedForGood' : 'recentlyDeleted.alreadyGone', { name: nameOf(item) }),
			deleted ? 'success' : 'info',
		);
		await remove(item);
	}
</script>

<svelte:head>
	<title>{m('recentlyDeleted.title')} — Threkir</title>
</svelte:head>

<div class="page">
	<PageHeader
		back={{ href: '/settings/account', label: m('settingsLayout.tabAccount') }}
		title={m('recentlyDeleted.title')}
		subtitle={view === 'off' ? undefined : m('recentlyDeleted.intro')}
	/>

	<!-- Takes focus when the control that had it is gone (the last row, Retry). -->
	<div class="content" bind:this={content} tabindex="-1" role="group" aria-label={m('recentlyDeleted.title')}>
		<div class="live-region" role="status">
			{#if view === 'loading'}
				<p class="visually-hidden">{m('shell.loading')}</p>
			{/if}
		</div>
		{#if view === 'loading'}
			<div class="items" aria-hidden="true">
				{#each [0, 1, 2] as i (i)}<SkeletonBlock height="9rem" radius="var(--radius-lg)" />{/each}
			</div>
		{:else if view === 'off'}
			<EmptyState icon="delete" title={m('recentlyDeleted.off')} data-testid="deleted-off" />
		{:else if view === 'failed'}
			<EmptyState
				icon="error"
				tone="danger"
				role="alert"
				title={m('recentlyDeleted.loadFailed')}
				text={why === 'recentlyDeleted.loadFailed' ? undefined : m(why)}
				data-testid="deleted-load-error"
			>
				{#snippet actions()}
					<button type="button" class="btn btn-outline tall" onclick={handsFocus(load, () => document.querySelector<HTMLElement>('[data-testid="deleted-retry"]') ?? content)} data-testid="deleted-retry">
						{m('settingsAccount.retry')}
					</button>
				{/snippet}
			</EmptyState>
		{:else if items.length === 0 && before === null}
			<EmptyState icon="delete" title={m('recentlyDeleted.emptyTitle')} text={m('recentlyDeleted.emptyBody')} data-testid="deleted-empty" />
		{:else}
			<ul class="items" data-testid="deleted-list">
				{#each items as item (item.key)}
					<li data-testid="deleted-item">
						<ListCard>
							<span class="name" id="name-{item.key}">{nameOf(item)}</span>
							{#if item.name !== null || item.kind !== 'run'}<span class="line">{kindLine(item)}</span>{/if}
							<span class="line">{m('recentlyDeleted.on', { date: formatDate(item.deletedAt) })}</span>
							<span class="line left" data-testid="deleted-time-left">{m('recentlyDeleted.daysLeft', { days: daysLeft(item.expiresAt, now) })}</span>
							{#if item.goneOnStrava}<span class="line left" data-testid="deleted-gone-on-strava">{m('recentlyDeleted.goneOnStrava')}</span>{/if}
							{#if problem?.key === item.key}
								<span class="item-problem" role="alert" data-testid="deleted-problem">{problem.text}</span>
							{/if}
							{#snippet actions()}
								<button
									type="button"
									class="btn btn-outline tall erase"
									id="delete-{item.key}"
									aria-labelledby="delete-{item.key} name-{item.key}"
									aria-disabled={busy !== null || loadingMore}
									onclick={() => askDelete(item)}
									data-testid="deleted-delete"
								>
									{m('recentlyDeleted.forGood')}
								</button>
								<button
									type="button"
									class="btn btn-outline tall"
									id="restore-{item.key}"
									aria-labelledby="restore-{item.key} name-{item.key}"
									aria-busy={busy === item.key}
									aria-disabled={busy !== null || loadingMore}
									onclick={() => restore(item)}
									data-testid="deleted-restore"
								>
									{busy === item.key && !confirming ? m('recentlyDeleted.restoring') : m('recentlyDeleted.restore')}
								</button>
							{/snippet}
						</ListCard>
					</li>
				{/each}
			</ul>
			{#if moreError}
				<p class="item-problem" role="alert" data-testid="deleted-more-error">{moreError}</p>
			{/if}
			{#if before !== null}
				<button
					type="button"
					class="btn btn-outline tall more"
					onclick={handsFocus(loadMore, () => content)}
					aria-disabled={loadingMore || busy !== null}
					aria-busy={loadingMore}
					data-testid="deleted-load-more"
				>
					{loadingMore ? m('shell.loading') : m('socialFeed.loadMore')}
				</button>
			{/if}
		{/if}
	</div>
</div>

<ConfirmDialog
	open={confirming !== null}
	title={confirming ? m('recentlyDeleted.confirmTitle', { name: nameOf(confirming) }) : ''}
	message={m('recentlyDeleted.confirmBody')}
	confirmLabel={m('recentlyDeleted.forGood')}
	danger
	onconfirm={confirmDelete}
	oncancel={() => (confirming = null)}
	data-testid="deleted-confirm"
/>

<style>
	.page {
		padding: var(--page-padding-y) var(--page-padding-x);
		max-width: 48rem;
	}
	.items {
		list-style: none;
		margin: 0;
		padding: 0;
		display: flex;
		flex-direction: column;
		gap: var(--space-md);
	}
	.name,
	.line,
	.item-problem {
		display: block;
		overflow-wrap: anywhere;
	}
	.name {
		font-weight: 600;
	}
	.line {
		margin-top: var(--space-2xs);
		font-size: 0.875rem;
		color: var(--color-text-secondary);
	}
	.left {
		color: var(--color-text);
	}
	.item-problem {
		margin: var(--space-sm) 0 0;
		font-size: 0.875rem;
		color: var(--color-danger-text);
	}
	.tall {
		min-height: var(--tap-target-min);
	}
	.erase {
		color: var(--color-danger-text);
		border-color: var(--color-danger-text);
	}
	.more {
		margin-top: var(--space-md);
	}
</style>
