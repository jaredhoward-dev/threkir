<script lang="ts">
	import { m } from '#lib/i18n/store.svelte.ts';
	import { refuseHeldEnter } from '#lib/util/held_enter.ts';
	import type { SessionVoice } from '#lib/social/session_voice_player.svelte.ts';

	let { voice }: { voice: SessionVoice } = $props();

	const label = $derived(voice.on ? m('session.voice.turnOff') : m('session.voice.turnOn'));
</script>

<button
	type="button"
	class="bar-btn"
	aria-label={label}
	title={label}
	onclick={voice.toggle}
	onkeydown={refuseHeldEnter}
	data-testid="session-voice"
	data-on={voice.on}
>
	<span class="material-symbols" aria-hidden="true">{voice.on ? 'volume_up' : 'volume_off'}</span>
</button>
