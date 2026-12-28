<script lang="ts">
	import type { Snippet } from 'svelte';
	import { page } from '$app/state';

	let { children }: { children: Snippet } = $props();
</script>

<!-- Kit keeps a page mounted when only its address parameter changes, and the
     workout, routine and session pages load once, on mount. One layout for all
     of them, because each layout file is a client chunk of its own. -->
{#key `${page.params.id ?? ''}/${page.params.routineId ?? ''}`}
	{@render children()}
{/key}
