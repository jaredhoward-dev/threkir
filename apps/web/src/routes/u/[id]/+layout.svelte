<script lang="ts">
	import type { Snippet } from 'svelte';
	import { page } from '$app/state';

	let { children }: { children: Snippet } = $props();
</script>

<!-- Kit keeps a page mounted when only its address parameter changes, and a
     followers list leads from one profile straight to the next. -->
{#key page.params.id}
	{@render children()}
{/key}
