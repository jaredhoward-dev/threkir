<script lang="ts">
	import type { Snippet } from 'svelte';
	import { page } from '$app/state';

	let { children }: { children: Snippet } = $props();
</script>

<!-- Kit keeps a page mounted when only its address parameter changes, and the
     route page and its roadbook hold state about the one they opened.
     Only the id is the key: both rewrite their own query, and that
     must not mount them again. -->
{#key page.params.id}
	{@render children()}
{/key}
