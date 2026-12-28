<script lang="ts">
	import type { Snippet } from 'svelte';
	import { page } from '$app/state';

	let { children }: { children: Snippet } = $props();
</script>

<!-- Kit keeps a page mounted when only its address parameter changes, and the
     meal and meal plan pages load once, on mount. One layout for both, because
     each layout file is a client chunk of its own. -->
{#key `${page.params.date ?? ''}/${page.params.slot ?? ''}/${page.params.id ?? ''}`}
	{@render children()}
{/key}
