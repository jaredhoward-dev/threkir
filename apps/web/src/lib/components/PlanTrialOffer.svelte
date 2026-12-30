<script lang="ts">
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { webCheckoutAvailable } from '#lib/billing/revenuecat.ts';
	import { proStorefront } from '#lib/billing/revenuecat_links.ts';
	import { coachEnabled } from '#lib/coach/coach_flag.ts';
	import { routeGenEnabled } from '#lib/routes/route_gen_flag.ts';
	import {
		dismissPlanTrialOffer,
		planTrialOffer,
		planTrialRaceKey,
		readDismissedTrialOffers,
	} from '#lib/training/plan_trial_offer.ts';

	interface Props {
		/// The day of the race the plan is being built for.
		raceDateIso: string;
		/// The calendar listing the race came from, when it came from one.
		raceListingId?: string | null;
	}

	let { raceDateIso, raceListingId = null }: Props = $props();

	// The same two questions the Pro page asks before it sells anything.
	const storefront = proStorefront(coachEnabled() || routeGenEnabled(), webCheckoutAvailable());

	const raceKey = $derived(planTrialRaceKey(raceDateIso, raceListingId));
	const userId = $derived(auth.user?.id ?? null);

	let dismissedKeys = $state<string[] | null>(null);
	$effect(() => {
		dismissedKeys = userId ? readDismissedTrialOffers(userId) : null;
	});

	const offer = $derived(
		planTrialOffer({
			tierKnown: userId !== null && dismissedKeys !== null,
			isPro: auth.isPro,
			planIsForRace: true,
			dismissed: dismissedKeys?.includes(raceKey) ?? false,
			storefront,
		})
	);

	const upgradeHref = '/settings/upgrade';
	function dismiss(): void {
		if (!userId) return;
		dismissedKeys = dismissPlanTrialOffer(userId, raceKey);
	}
</script>

{#if offer.kind !== 'none'}
	<aside class="plan-trial-offer" aria-labelledby="plan-trial-offer-heading" data-testid="plan-trial-offer">
		<h2 id="plan-trial-offer-heading">{m('planTrial.heading')}</h2>
		<p>{m('planTrial.unlocks')}</p>
		<p class="offer-quiet">{m('planTrial.freeStays')}</p>

		<div class="offer-actions">
			<a
				class="btn btn-secondary"
				href={upgradeHref}
				target="_blank"
				rel="noopener noreferrer"
				data-testid="plan-trial-link"
			>
				{m('planTrial.seePro')}
				<span class="visually-hidden">{m('planTrial.newTab')}</span>
			</a>
			<button class="btn btn-outline" type="button" onclick={dismiss} data-testid="plan-trial-dismiss">
				{m('planTrial.notNow')}
			</button>
		</div>
	</aside>
{/if}

<style>
	.plan-trial-offer {
		display: flex;
		flex-direction: column;
		gap: var(--space-sm);
		max-width: 48rem;
		margin-bottom: var(--space-lg);
		padding: var(--space-lg);
		background: var(--color-surface);
		border: 1px solid var(--color-border);
		border-radius: var(--radius-lg);
	}
	h2 {
		margin: 0;
		font-size: 1.05rem;
	}
	p {
		margin: 0;
	}
	.offer-quiet {
		font-size: 0.88rem;
		color: var(--color-text-secondary);
	}
	.offer-actions {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
</style>
