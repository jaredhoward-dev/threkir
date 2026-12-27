<script lang="ts">
	import type { Snippet } from 'svelte';
	import { page } from '$app/state';

	let { children }: { children: Snippet } = $props();
</script>

<!-- Kit keeps a page mounted when only its address parameter changes, and these
     pages load once, on mount. -->
{#key `${page.params.slug}/${page.params.id ?? ''}`}
	{@render children()}
{/key}
