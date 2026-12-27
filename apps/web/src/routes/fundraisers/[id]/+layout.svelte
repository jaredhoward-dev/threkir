<script lang="ts">
	import type { Snippet } from 'svelte';
	import { page } from '$app/state';

	let { children }: { children: Snippet } = $props();
</script>

<!-- Kit keeps a page mounted when only its address parameter changes, and a
     donor's amount and message belong to the fundraiser they were typed on. -->
{#key page.params.id}
	{@render children()}
{/key}
