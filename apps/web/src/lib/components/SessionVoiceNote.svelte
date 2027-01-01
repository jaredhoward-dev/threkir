<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import type { SpeechProblem } from '#lib/social/session_speaker.ts';

	let { problem }: { problem: SpeechProblem | null } = $props();

	const note = $derived.by(() => {
		switch (problem) {
			case null:
				return '';
			case 'unsupported':
				return m('session.voice.unsupported');
			case 'no_voice':
				return m('session.voice.noVoice');
			case 'blocked':
				return m('session.voice.blocked');
			case 'failed':
				return m('session.voice.failed');
		}
	});
</script>

<!-- Always mounted, so a screen reader is told when the note appears. -->
<p class="note" role="status" data-testid="session-voice-note">{note}</p>

<style>
	.note {
		margin: 0;
		padding: 0 var(--space-md) var(--space-xs);
		color: var(--color-text-secondary);
		text-align: center;
	}
	.note:empty {
		padding: 0;
	}
</style>
