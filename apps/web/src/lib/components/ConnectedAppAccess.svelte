<script lang="ts">
	// What a connected app can see, change and never reach, from the one list in
	// lib/oauth/consent.ts, so the consent screen and the Connected apps card
	// cannot tell the runner different things.
	import { m } from '#lib/i18n/store.svelte.ts';
	import { TRAINING_READ } from '#lib/oauth/consent.ts';
</script>

<h3>{m('oauthConsent.canHeading')}</h3>
<ul class="can">
	{#each TRAINING_READ.can as key (key)}<li>{m(key)}</li>{/each}
</ul>
<h3>{m('oauthConsent.changeHeading')}</h3>
<ul class="change">
	{#each TRAINING_READ.change as key (key)}<li>{m(key)}</li>{/each}
</ul>
<h3>{m('oauthConsent.cannotHeading')}</h3>
<ul class="cannot">
	{#each TRAINING_READ.cannot as key (key)}<li>{m(key)}</li>{/each}
</ul>

<style>
	h3 {
		font-size: 0.85rem;
		font-weight: 600;
		color: var(--color-text-secondary);
		margin: var(--space-sm) 0 var(--space-2xs);
	}
	ul {
		margin: 0;
		padding-inline-start: 1.25rem;
		line-height: 1.5;
	}
</style>
