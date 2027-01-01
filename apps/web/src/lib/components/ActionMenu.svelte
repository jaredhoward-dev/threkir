<script lang="ts">
	import { onMount } from 'svelte';
	import { MenuButton } from '#lib/util/menu_button.svelte.ts';
	import { fitsAsButtons, menuOrder, selectItem, type ActionMenuItem } from '#lib/util/action_menu.ts';

	/// The one overflow menu every page uses (issue #1561). One or two actions
	/// show as labelled buttons; three or more sit behind a trigger whose menu
	/// rows carry a tinted icon tile, the label and a line saying what each
	/// does, with destructive rows last. The trigger stays highlighted while
	/// its menu is open, and the menu keeps the keyboard and focus contract
	/// `MenuButton` gives every menu on the web.

	interface Props {
		items: ActionMenuItem[];
		/// The trigger's label, and the menu's name.
		label: string;
		/// The trigger's Material Symbols ligature.
		icon?: string;
		/// Classes for the trigger and for each labelled button.
		buttonClass?: string;
		/// Draw the trigger as its icon alone, named by `label`: a menu that
		/// repeats down a page (one per meal). Always a menu, however few items.
		iconOnly?: boolean;
		/// Always a menu behind the labelled trigger, however few items: a
		/// page whose actions change with the reader's role keeps one shape.
		menuOnly?: boolean;
		testid?: string;
	}

	let {
		items,
		label,
		icon = 'add',
		buttonClass = 'btn btn-outline',
		iconOnly = false,
		menuOnly = false,
		testid,
	}: Props = $props();

	const menu = new MenuButton();
	const uid = $props.id();

	let asButtons = $derived(!iconOnly && !menuOnly && fitsAsButtons(items));
	let ordered = $derived(menuOrder(items));

	function pick(item: ActionMenuItem) {
		if (item.disabled) return;
		menu.open = false;
		// The row is about to unmount, and a dialog it opens returns focus to
		// whatever held it.
		menu.trigger?.focus();
		selectItem(item);
	}

	function press(item: ActionMenuItem) {
		if (item.disabled) return;
		selectItem(item);
	}

	onMount(() => menu.listen());

	const EDGE_PX = 8;

	/// The panel hangs from the trigger's end. Where the trigger stands near
	/// the page's start and the panel is wider, it moves over rather than off
	/// the screen or under the sidebar.
	function keepOnPage(panel: HTMLElement) {
		const place = () => {
			panel.style.translate = '';
			const box = panel.getBoundingClientRect();
			const page = (panel.closest('#main-content') ?? document.documentElement).getBoundingClientRect();
			const over = Math.min(0, page.right - EDGE_PX - box.right);
			const shift = Math.max(over, page.left + EDGE_PX - box.left);
			if (shift !== 0) panel.style.translate = `${Math.round(shift)}px`;
		};
		const resized = new ResizeObserver(place);
		resized.observe(panel);
		addEventListener('resize', place);
		place();
		return () => {
			resized.disconnect();
			removeEventListener('resize', place);
		};
	}
</script>

{#if asButtons}
	<div class="action-buttons" data-testid={testid}>
		{#each items as item (item.id)}
			{#if item.href}
				<a
					class={buttonClass}
					href={item.disabled ? undefined : item.href}
					role={item.disabled ? 'link' : undefined}
					tabindex={item.disabled ? 0 : undefined}
					aria-disabled={item.disabled}
					target={item.external ? '_blank' : undefined}
					rel={item.external ? 'noopener noreferrer' : undefined}
					data-testid={item.testid}
					onclick={() => press(item)}
				>
					<span class="material-symbols" aria-hidden="true">{item.icon}</span>{item.label}
				</a>
			{:else}
				<button
					type="button"
					class={buttonClass}
					aria-disabled={item.disabled}
					data-testid={item.testid}
					onclick={() => press(item)}
				>
					<span class="material-symbols" aria-hidden="true">{item.icon}</span>{item.label}
				</button>
			{/if}
		{/each}
	</div>
{:else}
	<div class="action-menu" data-testid={testid}>
		<button
			bind:this={menu.trigger}
			type="button"
			class={[
				`${iconOnly ? 'icon-trigger' : buttonClass} action-menu-trigger`,
				{ open: menu.open },
			]}
			aria-label={iconOnly ? label : undefined}
			aria-haspopup="menu"
			aria-expanded={menu.open}
			onmousedown={menu.onTriggerMousedown}
			onclick={() => void menu.toggle()}
			onkeydown={menu.onTriggerKeydown}
			data-testid={testid ? `${testid}-trigger` : undefined}
		>
			<span class="material-symbols" aria-hidden="true">{icon}</span>
			{#if !iconOnly}
				{label}
				<span class="material-symbols caret" aria-hidden="true">expand_more</span>
			{/if}
		</button>
		{#if menu.open}
			<div
				bind:this={menu.panel}
				{@attach keepOnPage}
				class="action-menu-panel"
				role="menu"
				tabindex="-1"
				aria-label={label}
				onkeydown={menu.onPanelKeydown}
				onfocusout={menu.onPanelFocusout}
			>
				{#each ordered as item, i (item.id)}
					{#if item.destructive && i > 0 && !ordered[i - 1].destructive}
						<div class="action-menu-sep" role="separator"></div>
					{/if}
					{#snippet row()}
						<span class="action-menu-tile" aria-hidden="true">
							<span class="material-symbols">{item.icon}</span>
						</span>
						<span class="action-menu-text">
							<span id="{uid}-{item.id}-label">{item.label}</span>
							{#if item.description}
								<span class="action-menu-desc" id="{uid}-{item.id}-desc">{item.description}</span>
							{/if}
						</span>
					{/snippet}
					{#if item.href}
						<a
							class={['action-menu-item', { danger: item.destructive }]}
							role="menuitem"
							href={item.disabled ? undefined : item.href}
							tabindex={item.disabled ? -1 : undefined}
							aria-disabled={item.disabled}
							target={item.external ? '_blank' : undefined}
							rel={item.external ? 'noopener noreferrer' : undefined}
							aria-labelledby="{uid}-{item.id}-label"
							aria-describedby={item.description ? `${uid}-${item.id}-desc` : undefined}
							data-testid={item.testid}
							onclick={() => pick(item)}
						>
							{@render row()}
						</a>
					{:else}
						<button
							type="button"
							class={['action-menu-item', { danger: item.destructive }]}
							role="menuitem"
							aria-disabled={item.disabled}
							aria-labelledby="{uid}-{item.id}-label"
							aria-describedby={item.description ? `${uid}-${item.id}-desc` : undefined}
							data-testid={item.testid}
							onclick={() => pick(item)}
						>
							{@render row()}
						</button>
					{/if}
				{/each}
			</div>
		{/if}
	</div>
{/if}

<style>
	.action-buttons {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
	.action-menu {
		position: relative;
		display: inline-flex;
	}
	.icon-trigger {
		display: grid;
		place-items: center;
		width: var(--tap-target-min);
		height: var(--tap-target-min);
		border: 1px solid transparent;
		border-radius: var(--radius-md);
		background: none;
		color: var(--color-text-secondary);
		cursor: pointer;
	}
	.icon-trigger:hover {
		background: var(--color-bg-secondary);
		color: var(--color-text);
	}
	.action-menu-trigger .caret {
		transition: transform var(--transition-fast);
	}
	.action-menu-trigger.open {
		background: color-mix(in srgb, var(--color-primary) 16%, var(--color-surface));
		border-color: var(--color-primary);
		outline: 2px solid var(--color-primary);
		outline-offset: 1px;
	}
	.action-menu-trigger.open .caret {
		transform: rotate(180deg);
	}
	.action-menu-panel {
		position: absolute;
		top: calc(100% + 0.3rem);
		inset-inline-end: 0;
		z-index: 60;
		min-width: min(16rem, calc(100vw - var(--main-offset) - 32px));
		max-width: min(22rem, calc(100vw - var(--main-offset) - 32px));
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-md);
		box-shadow: var(--shadow-lg);
		padding: 0.3rem;
		display: flex;
		flex-direction: column;
		gap: 0.1rem;
	}
	.action-menu-item {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		min-height: var(--tap-target-min);
		padding: 0.45rem var(--space-sm);
		border: none;
		border-radius: var(--radius-sm);
		background: none;
		color: var(--color-text);
		font: inherit;
		font-size: 0.95rem;
		text-align: start;
		text-decoration: none;
		cursor: pointer;
	}
	.action-menu-item:hover,
	.action-menu-item:focus-visible {
		background: var(--color-bg-secondary);
		outline: none;
	}
	.action-menu-tile {
		flex: none;
		display: grid;
		place-items: center;
		width: 2.4rem;
		height: 2.4rem;
		border-radius: 0.75rem;
		background: color-mix(in srgb, var(--color-primary) 16%, transparent);
		color: var(--color-primary);
	}
	.action-menu-tile .material-symbols {
		font-size: 1.2rem;
	}
	.action-menu-text {
		display: flex;
		flex-direction: column;
		gap: 0.1rem;
		min-width: 0;
	}
	.action-menu-desc {
		font-size: 0.8rem;
		color: var(--color-text-secondary);
	}
	.action-menu-item[aria-disabled='true'],
	.action-buttons [aria-disabled='true'] {
		opacity: 0.55;
		cursor: not-allowed;
	}
	.action-menu-item[aria-disabled='true']:hover {
		background: none;
	}
	.action-menu-item.danger {
		color: var(--color-danger-text);
	}
	.action-menu-item.danger .action-menu-tile {
		background: color-mix(in srgb, var(--color-danger) 14%, transparent);
		color: var(--color-danger-text);
	}
	.action-menu-sep {
		height: 1px;
		margin: 0.25rem 0.5rem;
		background: var(--color-border);
	}

	@media (max-width: 17rem) {
		.action-menu-panel {
			min-width: 0;
			width: max-content;
		}
	}
</style>
