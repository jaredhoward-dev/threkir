<script lang="ts">
	import type { Snippet } from 'svelte';
	import { page } from '$app/state';

	let { children }: { children: Snippet } = $props();
</script>

<!-- Kit keeps a page mounted when only its address parameter changes, and the
     plan, workout and library plan pages hold state about the one they opened.
     One layout for all of them, because each layout file is a client chunk of
     its own. -->
{#key `${page.params.id ?? ''}/${page.params.wid ?? ''}`}
	{@render children()}
{/key}
