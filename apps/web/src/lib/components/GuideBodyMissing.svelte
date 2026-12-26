<script lang="ts">
	/// What stands in for a guide's text when its chunk is not here: the text
	/// the server wrote, when this page was opened cold and that is still on
	/// screen, else the failure with its Retry, else (a language just picked,
	/// still downloading) nothing yet. A component rather than a branch in the
	/// page, because a branch there would change the prerendered HTML.
	import { m } from '#lib/i18n/store.svelte.ts';
	import GuideLoadFailed from './GuideLoadFailed.svelte';

	let {
		html,
		failed,
		retrying,
		onretry,
	}: { html: string | null; failed: boolean; retrying: boolean; onretry: () => Promise<void> } = $props();
</script>

{#if html !== null}
	<!-- This page's own prerendered markup, read back before hydration: repo
	     content, never user input. -->
	{@html html}
{:else if failed}
	<GuideLoadFailed message={m('learn.bodyLoadFailed')} {retrying} {onretry} />
{:else}
	<div aria-busy="true"></div>
{/if}
