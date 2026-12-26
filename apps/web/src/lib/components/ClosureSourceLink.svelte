<script lang="ts">
	// The source of a course closure, as a link out (decisions § 3344). The
	// address was read out of the course's note by readClosureNote, which
	// passes only http(s).
	import { m } from '#lib/i18n/store.svelte.ts';
	import type { ClosureSource } from '#lib/parks/closure_note.ts';

	let { source }: { source: ClosureSource } = $props();
</script>

<a href={source.url} target="_blank" rel="noopener noreferrer nofollow" data-testid="park-course-closure-source">
	{m('parks.closureSource', { name: source.name })}
</a>
