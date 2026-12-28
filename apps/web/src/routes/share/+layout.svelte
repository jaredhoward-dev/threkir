<script lang="ts">
	import type { Snippet } from 'svelte';
	import { page } from '$app/state';

	let { children }: { children: Snippet } = $props();
</script>

<!-- Kit keeps a page mounted when only its address parameter changes, and a
     share page counts its view and holds its state once, on mount. One layout
     for all of them, because each layout file is a client chunk of its own. -->
{#key `${page.params.id}/${page.params.slug}/${page.params.region}/${page.params.park}/${page.params.course}`}
	{@render children()}
{/key}
