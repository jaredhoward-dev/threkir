<script lang="ts">
	import { handsFocus } from '#lib/util/focus_handoff.ts';
	import { untrack } from 'svelte';
	import { m as t } from '#lib/i18n/store.svelte.ts';
	import { isRestAnnouncementMark } from './rest_timer.ts';

	interface Props {
		seconds: number;
		ondone: () => void;
		onskip: () => void;
	}

	let { seconds, ondone, onskip }: Props = $props();

	let remaining = $state(0);
	let announcement = $state('');

	$effect(() => {
		remaining = seconds;
		announcement = untrack(() => t('gym.session.restAnnounce', { seconds }));
		let id: ReturnType<typeof setInterval> | null = setInterval(() => {
			remaining -= 1;
			if (isRestAnnouncementMark(remaining)) {
				announcement = t('gym.session.restAnnounce', { seconds: remaining });
			}
			if (remaining <= 0) {
				remaining = 0;
				if (id != null) clearInterval(id);
				id = null;
				try {
					ondone();
				} catch (e) {
					console.error('rest timer ondone failed', e);
				}
			}
		}, 1000);
		return () => {
			if (id != null) clearInterval(id);
		};
	});
</script>

<span class="visually-hidden" role="status">{announcement}</span>
<div class="rest" role="timer" data-testid="gym-rest-timer">
	<span class="material-symbols rest-icon" aria-hidden="true">timer</span>
	<span class="rest-label section-label">{t('gym.session.rest')}</span>
	<span class="rest-remaining" data-testid="rest-remaining">
		{t('gym.session.restRemaining', { seconds: remaining })}
	</span>
	<button type="button" class="btn btn-secondary btn-sm" onclick={handsFocus(onskip)} data-testid="rest-skip">
		{t('gym.session.restSkip')}
	</button>
</div>

<style>
	.rest {
		display: flex;
		align-items: center;
		gap: var(--space-sm);
		padding: var(--space-md) var(--space-lg);
		background: var(--color-bg-secondary);
		border-radius: var(--radius-md);
	}
	.rest-icon {
		color: var(--color-text-secondary);
	}
	.rest-label {
		color: var(--color-text-tertiary);
	}
	.rest-remaining {
		font-size: 1.4rem;
		font-weight: 700;
		font-variant-numeric: tabular-nums;
		color: var(--color-text);
		margin-inline-end: auto;
	}
</style>
