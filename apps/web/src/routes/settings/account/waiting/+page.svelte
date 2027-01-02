<script lang="ts">
	/// Waiting for you (issue #1684 P3.3, decisions § 3222): what connected
	/// apps want to change or delete among the things the runner logged, to
	/// approve or refuse, and what they changed already, to undo. Home and the
	/// Account page link here only while the `mcp_own_data_write` switch is on;
	/// opened by its address before then, it says it is not available.
	import { onMount, tick } from 'svelte';
	import ConfirmDialog from '#lib/components/ConfirmDialog.svelte';
	import EmptyState from '#lib/components/EmptyState.svelte';
	import ListCard from '#lib/components/ListCard.svelte';
	import PageHeader from '#lib/components/PageHeader.svelte';
	import SectionHeader from '#lib/components/SectionHeader.svelte';
	import SkeletonBlock from '#lib/components/SkeletonBlock.svelte';
	import { activeFormatLocale, formatDate, formatDuration } from '#lib/format/time.ts';
	import { formatDistance, formatWeight } from '#lib/format/units.svelte.ts';
	import { errorCopy, errorCopyKey, loadFailedKey } from '#lib/i18n/error_copy.ts';
	import type { MessageKey } from '#lib/i18n/messages.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import {
		answeredInKey,
		answerSaid,
		canApprove,
		changeText,
		deleteFacts,
		kindKey,
		parseChangeRequests,
		planEndText,
		settingChanged,
		undoSaid,
		type ChangeRequest,
		type Wording,
	} from '#lib/settings/change_requests.ts';
	import {
		fetchChangeRows,
		isWaitingOff,
		sendAnswer,
		sendUndo,
		showChangedSettings,
	} from '#lib/settings/change_requests_api.ts';
	import { isRunInUse } from '#lib/settings/recently_deleted.ts';
	import { settingsPing } from '#lib/settings/settings_ping.ts';
	import { showToast } from '#lib/stores/toast.svelte.ts';

	type Press = 'approve' | 'refuse' | 'undo';

	let view = $state<'loading' | 'off' | 'failed' | 'ready'>('loading');
	let why = $state<MessageKey>('waiting.loadFailed');
	let items = $state<ChangeRequest[]>([]);
	/// The press being sent. One at a time, and until the list is read again, so
	/// a second press cannot act on a request already answered.
	let busy = $state<{ id: string; press: Press } | null>(null);
	let problem = $state<{ id: string; text: string } | null>(null);
	let content = $state<HTMLDivElement>();
	/// The plan end the runner pressed Approve on. Nothing undoes it, so it is
	/// confirmed first (conventions.md, Destructive actions).
	let ending = $state<ChangeRequest | null>(null);

	const waiting = $derived(items.filter((r) => !r.applied));
	const applied = $derived(items.filter((r) => r.applied));

	const wording: Wording = $derived({
		m,
		locale: activeFormatLocale(),
		weight: formatWeight,
		when,
		duration: formatDuration,
		distance: formatDistance,
	});

	async function read(): Promise<boolean> {
		try {
			items = parseChangeRequests(await fetchChangeRows());
			view = 'ready';
			return true;
		} catch (e) {
			if (isWaitingOff(e)) {
				view = 'off';
				return true;
			}
			console.error('waiting for you: load failed', e);
			why = loadFailedKey(e, 'waiting.loadFailed');
			return false;
		}
	}

	async function load() {
		view = 'loading';
		problem = null;
		if (!(await read())) view = 'failed';
	}

	onMount(load);

	async function retry() {
		await load();
		await tick();
		content?.focus();
	}

	function when(iso: string): string {
		return new Date(iso).toLocaleString(activeFormatLocale(), {
			day: 'numeric',
			month: 'short',
			year: 'numeric',
			hour: 'numeric',
			minute: '2-digit',
		});
	}

	function nameOf(r: ChangeRequest): string {
		return r.name ?? m(kindKey(r.kind));
	}

	function askLine(r: ChangeRequest): string {
		const says: [named: MessageKey, removed: MessageKey] =
			r.action === 'end'
				? ['waiting.asksEnd', 'waiting.asksEndRemoved']
				: r.applied
					? r.action === 'delete'
						? ['waiting.deletedBy', 'waiting.deletedByRemoved']
						: ['waiting.changedBy', 'waiting.changedByRemoved']
					: r.action === 'delete'
						? ['waiting.asksDelete', 'waiting.asksDeleteRemoved']
						: ['waiting.asksEdit', 'waiting.asksEditRemoved'];
		return r.app ? m(says[0], { app: r.app }) : m(says[1]);
	}

	/// Being offline has a remedy of its own, and a run the database will not
	/// delete says why (decisions § 3407); any other failure says that the answer
	/// is not known to have arrived.
	function failure(e: unknown, press: Press): string {
		if (isRunInUse(e)) return m('recentlyDeleted.runInUse');
		const copy = errorCopy(e, m, 'waiting for you');
		if (errorCopyKey(e) === 'errorCopy.offline') return copy;
		return m(press === 'undo' ? 'waiting.undoFailed' : 'waiting.answerFailed');
	}

	function askToEnd(r: ChangeRequest) {
		if (!busy) ending = r;
	}

	async function confirmEnd() {
		const r = ending;
		ending = null;
		if (r) await send(r, 'approve');
	}

	async function send(r: ChangeRequest, press: Press) {
		if (busy) return;
		busy = { id: r.id, press };
		problem = null;
		const name = nameOf(r);
		let failed: string | null = null;
		let settingsChanged = false;
		try {
			const answer = press === 'undo' ? await sendUndo(r.id) : await sendAnswer(r.id, press === 'approve');
			settingsChanged = settingChanged(r.kind, press, answer);
			const said = press === 'undo' ? undoSaid(answer) : answerSaid(answer, r.action);
			if (said) showToast(m(said.key, { name }), said.tone);
			else failed = failure(null, press);
		} catch (e) {
			// Also what a delete answers once Recently deleted is switched off; the
			// read below tells that from this page being off.
			failed = failure(e, press);
		}
		const fresh = await read();
		if (failed !== null && view !== 'off') {
			// A lost reply can hide an answer that did arrive: the row says to try
			// again only while its button is still there to press.
			if (items.some((i) => i.id === r.id && i.applied === r.applied)) problem = { id: r.id, text: failed };
			else {
				showToast(m('waiting.unsure'), 'info');
				settingsChanged = r.kind === 'setting' && press !== 'refuse';
			}
		} else if (!fresh) {
			view = 'failed';
		}
		// The change is saved whatever happens here: a failed read leaves the
		// old units showing until the settings are next loaded.
		if (settingsChanged) {
			await showChangedSettings().catch((e) => console.error('waiting for you: settings not refreshed', e));
			settingsPing.announce();
		}
		busy = null;
		await tick();
		const button = document.getElementById(`${press}-${r.id}`);
		(button ?? content)?.focus();
	}
</script>

<svelte:head>
	<title>{m('waiting.title')} — Threkir</title>
</svelte:head>

{#snippet side(label: string, lines: string[], none: string)}
	<dd>
		<span class="side">{label}</span>
		<span class="value">
			{#each lines as line, i (i)}<span>{line}</span>{:else}<span class="nothing">{none}</span>{/each}
		</span>
	</dd>
{/snippet}

{#snippet button(r: ChangeRequest, press: Press, label: string, tone: string)}
	<button
		type="button"
		class="btn {tone} tall"
		id="{press}-{r.id}"
		aria-labelledby="{press}-{r.id} name-{r.id}"
		aria-busy={busy?.id === r.id && busy.press === press}
		aria-disabled={busy !== null}
		onclick={() => (press === 'approve' && r.action === 'end' ? askToEnd(r) : send(r, press))}
		data-testid="waiting-{press}"
	>
		{busy?.id === r.id && busy.press === press ? m('waiting.sending') : label}
	</button>
{/snippet}

{#snippet card(r: ChangeRequest)}
	<li data-testid={r.applied ? 'waiting-applied' : 'waiting-request'}>
		<ListCard>
			{const answeredIn = $derived(answeredInKey(r))}
			<h3 class="name" id="name-{r.id}">{nameOf(r)}</h3>
			<p class="line">
				{r.date ? m('waiting.kindDate', { kind: m(kindKey(r.kind)), date: formatDate(r.date) }) : m(kindKey(r.kind))}
			</p>
			<p class="ask">{askLine(r)}</p>
			{#if answeredIn}<p class="line" data-testid="waiting-answered-in">{m(answeredIn)}</p>{/if}
			{#if r.action === 'end'}
				{const plan = $derived(planEndText(r))}
				{#if plan.start && plan.end}
					<p class="line" data-testid="waiting-plan-dates">
						{m('waiting.planDates', { start: formatDate(plan.start), end: formatDate(plan.end) })}
					</p>
				{/if}
				{#if plan.ending}
					<p class="line" data-testid="waiting-plan-ending">
						{m(plan.ending === 'completed' ? 'waiting.planEndCompleted' : 'waiting.planEndAbandoned')}
					</p>
				{:else}
					<p class="line" data-testid="waiting-partial">{m('waiting.partial')}</p>
				{/if}
				<p class="no-undo" data-testid="waiting-no-undo">{m('waiting.planEndNoUndo')}</p>
			{:else if r.action === 'delete'}
				{const held = $derived(deleteFacts(r, wording))}
				{#if held.facts.length > 0}
					<dl>
						{#each held.facts as fact, i (i)}
							<div class="fact"><dt>{fact.label}</dt><dd class="value">{fact.value}</dd></div>
						{/each}
					</dl>
				{/if}
				{#if held.partial}<p class="line" data-testid="waiting-partial">{m('waiting.partial')}</p>{/if}
				{#if !r.applied}<p class="line">{m('waiting.trashNote')}</p>{/if}
			{:else}
				{const change = $derived(changeText(r, wording))}
				<dl data-testid="waiting-diff">
					{#each change.lines as line, i (i)}
						<div class="diff">
							<dt>{line.label}</dt>
							{@render side(m(r.applied ? 'waiting.before' : 'waiting.now'), line.before, m('waiting.none'))}
							{@render side(m(r.applied ? 'waiting.now' : 'waiting.new'), line.after, m('waiting.removed'))}
						</div>
					{/each}
				</dl>
				{#if change.partial}<p class="line" data-testid="waiting-partial">{m('waiting.partial')}</p>{/if}
			{/if}
			{#if r.expiresAt}
				<p class="line">{m(r.applied ? 'waiting.undoUntil' : 'waiting.answerBy', { when: when(r.expiresAt) })}</p>
			{/if}
			{#if problem?.id === r.id}
				<p class="item-problem" role="alert" data-testid="waiting-problem">{problem.text}</p>
			{/if}
			{#snippet actions()}
				{#if r.applied}
					{@render button(r, 'undo', m('waiting.undo'), 'btn-outline')}
				{:else}
					{@render button(r, 'refuse', m('waiting.refuse'), 'btn-outline')}
					{#if canApprove(r)}
						{@render button(r, 'approve', m('waiting.approve'), r.action === 'end' ? 'btn-danger' : 'btn-primary')}
					{/if}
				{/if}
			{/snippet}
		</ListCard>
	</li>
{/snippet}

<ConfirmDialog
	open={ending !== null}
	title={ending ? m('waiting.planEndConfirmTitle', { name: nameOf(ending) }) : ''}
	message={m('waiting.planEndNoUndo')}
	confirmLabel={m('waiting.planEndConfirm')}
	danger
	onconfirm={confirmEnd}
	oncancel={() => (ending = null)}
	data-testid="waiting-end-confirm"
/>

<div class="page">
	<PageHeader
		back={{ href: '/settings/account', label: m('settingsLayout.tabAccount') }}
		title={m('waiting.title')}
		subtitle={view === 'off' ? undefined : m('waiting.intro')}
	/>

	<!-- Takes focus when the button that had it is gone (an answered request, Retry). -->
	<div class="content" bind:this={content} tabindex="-1" role="group" aria-label={m('waiting.title')}>
		<div class="live-region" role="status">
			{#if view === 'loading'}
				<p class="visually-hidden">{m('shell.loading')}</p>
			{/if}
		</div>
		{#if view === 'loading'}
			<div class="items" aria-hidden="true">
				{#each [0, 1] as i (i)}<SkeletonBlock height="12rem" radius="var(--radius-lg)" />{/each}
			</div>
		{:else if view === 'off'}
			<EmptyState icon="hourglass_empty" title={m('waiting.off')} data-testid="waiting-off" />
		{:else if view === 'failed'}
			<EmptyState icon="error" tone="danger" role="alert" title={m('waiting.loadFailed')} text={why === 'waiting.loadFailed' ? undefined : m(why)} data-testid="waiting-load-error">
				{#snippet actions()}
					<button type="button" class="btn btn-outline tall" onclick={retry} data-testid="waiting-retry">
						{m('settingsAccount.retry')}
					</button>
				{/snippet}
			</EmptyState>
		{:else}
			{#if waiting.length === 0}
				<EmptyState
					icon="check_circle"
					title={m('waiting.emptyTitle')}
					text={m('waiting.emptyBody')}
					data-testid="waiting-empty"
				/>
			{:else}
				<SectionHeader label={m('waiting.askedHeading')} />
				<ul class="items" data-testid="waiting-list">
					{#each waiting as r (r.id)}{@render card(r)}{/each}
				</ul>
			{/if}
			{#if applied.length > 0}
				<div class="done">
					<SectionHeader label={m('waiting.doneHeading')} />
					<ul class="items" data-testid="waiting-applied-list">
						{#each applied as r (r.id)}{@render card(r)}{/each}
					</ul>
				</div>
			{/if}
		{/if}
	</div>
</div>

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
	.done {
		margin-top: var(--space-xl);
	}
	.name,
	.line,
	.ask,
	.item-problem,
	dl,
	dd {
		margin: 0;
		overflow-wrap: anywhere;
	}
	.name {
		font-size: 1rem;
		font-weight: 600;
	}
	.line,
	.item-problem {
		margin-top: var(--space-2xs);
		font-size: 0.875rem;
		color: var(--color-text-secondary);
	}
	.ask {
		margin-top: var(--space-sm);
	}
	dl {
		margin: var(--space-sm) 0;
		display: grid;
		gap: var(--space-sm);
	}
	.diff {
		padding-inline-start: var(--space-sm);
		border-inline-start: 2px solid var(--color-border);
	}
	.fact {
		display: flex;
		flex-wrap: wrap;
		gap: 0 var(--space-sm);
	}
	dt {
		font-size: 0.875rem;
		font-weight: 600;
	}
	.diff dd {
		display: flex;
		gap: var(--space-sm);
		font-size: 0.9375rem;
	}
	.side {
		flex: 0 0 4.5rem;
		color: var(--color-text-secondary);
	}
	.value {
		min-width: 0;
		white-space: pre-line;
	}
	.diff .value {
		display: grid;
	}
	.nothing {
		font-style: italic;
		color: var(--color-text-secondary);
	}
	.item-problem {
		color: var(--color-danger-text);
	}
	.no-undo {
		margin: var(--space-sm) 0 0;
		font-weight: 600;
		overflow-wrap: anywhere;
	}
	.tall {
		min-height: var(--tap-target-min);
	}
</style>
