<!--
	A list that may hold thousands of rows (decisions § 3511): the first
	`LONG_LIST_FIRST` of each group are drawn, "Show more" doubles that, and a
	search over the whole list appears once it is longer. `isPinned` rows (the
	viewer, people they follow) are always drawn, after the cut and with their
	true place. A list of up to `LONG_LIST_FIRST` rows looks as if this were not
	here.

	The caller draws the rows, so a list and a table both fit. Each row element
	takes `{@attach track(key)}`; a row whose text follows the clock asks
	`onScreen(key)` which clock to read.
-->
<script lang="ts" module>
	import type { Snippet } from 'svelte';
	import type { Attachment } from 'svelte/attachments';
	import type { DrawnRow } from '#lib/util/long_list.ts';

	export interface LongListGroup {
		key: string;
		items: readonly unknown[];
		/// The key of the group whose heading this one stands under. That group
		/// is still drawn when only this one matches a search.
		under?: string;
	}

	export interface RowTools {
		track: (key: string) => Attachment<HTMLElement>;
		onScreen: (key: string) => boolean;
	}
</script>

<script lang="ts" generics="G extends LongListGroup">
	import { onDestroy } from 'svelte';
	import { SvelteSet } from 'svelte/reactivity';
	import AppSearchField from '#lib/components/AppSearchField.svelte';
	import { formatInteger } from '#lib/format/number.ts';
	import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { LONG_LIST_FIRST, drawRows } from '#lib/util/long_list.ts';

	let {
		groups,
		label,
		keyOf,
		textOf,
		isPinned = () => false,
		searchLabel,
		testid = 'long-list',
		group: draw,
	}: {
		groups: readonly G[];
		/// Names the list, for a page that has two.
		label: string;
		keyOf: (item: G['items'][number]) => string;
		/// What the search reads. Only what the row shows: finding a runner by
		/// something hidden would give it away.
		textOf: (item: G['items'][number]) => string;
		isPinned?: (item: G['items'][number]) => boolean;
		searchLabel: string;
		testid?: string;
		group: Snippet<[G, DrawnRow<G['items'][number]>[], RowTools]>;
	} = $props();

	const uid = $props.id();
	let query = $state('');
	let limits = $state<Record<string, number>>({});
	let said = $state('');

	const searching = $derived(query.trim() !== '');
	const limitOf = (key: string) => limits[key] ?? LONG_LIST_FIRST;
	const total = $derived(groups.reduce((n, g) => n + g.items.length, 0));
	const parts = $derived(
		groups.map((g) => ({
			group: g,
			...drawRows(g.items as readonly G['items'][number][], { limit: limitOf(g.key), query, textOf, isPinned }),
		})),
	);
	const visible = $derived(
		searching
			? parts.filter((p) => p.matched > 0 || parts.some((q) => q.group.under === p.group.key && q.matched > 0))
			: parts,
	);

	const count = (n: number) => formatInteger(n, currentLocale());
	const showing = (drawn: number, matched: number) =>
		m('longList.showing', { shown: count(drawn), total: count(matched) });
	const noMatch = $derived(m('socialPeople.noMatch', { query: query.trim() }));

	// Said for what the reader did, never for a refresh: a live board's total
	// moves all day.
	function say() {
		const matched = parts.reduce((n, p) => n + p.matched, 0);
		said = matched === 0 ? noMatch : showing(parts.reduce((n, p) => n + p.rows.length, 0), matched);
	}

	let firstNew: string | undefined;
	function showMore(key: string) {
		const rowsOf = () => (parts.find((p) => p.group.key === key)?.rows ?? []).map((r) => keyOf(r.item));
		const before = new Set(rowsOf());
		limits[key] = limitOf(key) * 2;
		firstNew = rowsOf().find((k) => !before.has(k));
		say();
	}

	const elements = new Map<string, HTMLElement>();
	const keys = new WeakMap<Element, string>();
	const offScreen = new SvelteSet<string>();
	let watcher: IntersectionObserver | undefined;

	function watch(): IntersectionObserver | undefined {
		if (typeof IntersectionObserver === 'undefined') return undefined;
		return (watcher ??= new IntersectionObserver(
			(entries) => {
				for (const entry of entries) {
					const key = keys.get(entry.target);
					if (key === undefined || elements.get(key) !== entry.target) continue;
					if (entry.isIntersecting) offScreen.delete(key);
					else offScreen.add(key);
				}
			},
			{ rootMargin: '200px 0px' },
		));
	}

	// One attachment per key: a new function for the same row is a new
	// attachment to Svelte, which would unwatch and rewatch every row each
	// time the list is refreshed.
	const attachments = new Map<string, Attachment<HTMLElement>>();
	const track = (key: string): Attachment<HTMLElement> => {
		let attachment = attachments.get(key);
		if (!attachment) {
			attachment = (node) => {
				elements.set(key, node);
				keys.set(node, key);
				watch()?.observe(node);
				return () => {
					watcher?.unobserve(node);
					if (elements.get(key) !== node) return;
					elements.delete(key);
					offScreen.delete(key);
					attachments.delete(key);
				};
			};
			attachments.set(key, attachment);
		}
		return attachment;
	};
	const tools: RowTools = { track, onScreen: (key) => !offScreen.has(key) };

	onDestroy(() => watcher?.disconnect());
</script>

<div role="group" aria-label={label}>
	{#if total > LONG_LIST_FIRST || query !== ''}
		<div class="find">
			<AppSearchField bind:value={query} label={searchLabel} testid="{testid}-search" oninput={say} />
		</div>
		<p class="visually-hidden" role="status">{said}</p>
	{/if}
	{#if searching && visible.length === 0}
		<p class="note" data-testid="{testid}-none">{noMatch}</p>
	{/if}
	{#each visible as part (part.group.key)}
		{@render draw(part.group, part.rows, tools)}
		{#if part.next > 0}
			<div class="more">
				<span class="note" id="{uid}-{part.group.key}" data-testid="{testid}-count">
					{showing(part.rows.length, part.matched)}
				</span>
				<button
					type="button"
					class="btn btn-outline"
					aria-describedby="{uid}-{part.group.key}"
					data-testid="{testid}-more"
					onclick={handsFocus(
						() => showMore(part.group.key),
						() => (firstNew === undefined ? null : elements.get(firstNew)),
					)}>{m('runs.showMore', { count: count(part.next) })}</button
				>
			</div>
		{/if}
	{/each}
</div>

<style>
	.find {
		display: flex;
		margin-bottom: var(--space-sm);
	}
	.note {
		margin: 0;
		font-size: 0.85rem;
		color: var(--color-text-secondary);
		font-variant-numeric: tabular-nums;
	}
	.more {
		display: flex;
		flex-wrap: wrap;
		align-items: center;
		justify-content: space-between;
		gap: var(--space-sm);
		margin-block: var(--space-sm) var(--space-md);
	}
</style>
