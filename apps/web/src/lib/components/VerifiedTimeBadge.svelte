<script lang="ts">
	// The verified tier on a park course board row (issue #1455, decisions
	// § 2639): the server says the time was recorded live by the app or a
	// watch with clean signals. The flag is the RPC's; nothing here derives
	// it. Not the club `VerifiedBadge`: that ribbon means "the official
	// operator", which a runner's time is not.
	import { m } from '#lib/i18n/store.svelte.ts';

	// One announced name, "Verified. Recorded live…", joined by the locale's
	// own sentence template (ja "。"), the same as the phone's badge.
	const described = $derived(
		m('common.sentencePair', { first: m('parks.verifiedBadge'), second: m('parks.verifiedHint') }),
	);
</script>

<span class="verified-time" title={described} data-testid="board-verified">
	<span class="material-symbols" aria-hidden="true">verified</span>
	<span class="label" aria-hidden="true">{m('parks.verifiedBadge')}</span>
	<span class="visually-hidden">{described}</span>
</span>

<style>
	.verified-time {
		display: inline-flex;
		align-items: center;
		gap: 0.2rem;
		color: var(--color-text-secondary);
		font-size: 0.75rem;
		font-weight: 400;
		flex-shrink: 0;
		white-space: nowrap;
	}
	.material-symbols {
		font-family: 'Material Symbols Outlined', system-ui;
		font-size: 1rem;
	}
	@media (max-width: 30rem) {
		.label {
			display: none;
		}
	}
</style>
