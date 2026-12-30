<script lang="ts">
	import { page } from '$app/state';
	import { auth } from '#lib/stores/auth.svelte.ts';
	import { m } from '#lib/i18n/store.svelte.ts';
	import { formatPrice } from '#lib/format/format_price.ts';
	import { formatDate } from '#lib/format/time.ts';
	import { todayISO } from '#lib/training/training.ts';
	import { proCheckoutUrl, webCheckoutAvailable } from '#lib/billing/revenuecat.ts';
	import { proStorefront } from '#lib/billing/revenuecat_links.ts';
	import { coachEnabled } from '#lib/coach/coach_flag.ts';
	import { routeGenEnabled } from '#lib/routes/route_gen_flag.ts';
	import {
		dismissPlanTrialOffer,
		planTrialOffer,
		planTrialRaceKey,
		readDismissedTrialOffers,
		type PlanTrialTerms,
	} from '#lib/training/plan_trial_offer.ts';

	interface Props {
		/// The day of the race the plan is being built for.
		raceDateIso: string;
		/// The calendar listing the race came from, when it came from one.
		raceListingId?: string | null;
		/// The trial the web checkout grants. Null while it grants none, and
		/// then the offer is a link to the Pro page with no terms stated.
		trial?: PlanTrialTerms | null;
	}

	let { raceDateIso, raceListingId = null, trial = null }: Props = $props();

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
			trial,
			todayIso: todayISO(),
		})
	);

	const upgradeHref = '/settings/upgrade';
	const checkoutHref = $derived(
		offer.kind === 'trial' && userId
			? proCheckoutUrl(userId, offer.plan, `${page.url.origin}${upgradeHref}`)
			: null
	);

	const date = $derived(offer.kind === 'trial' ? formatDate(offer.firstChargeIso) : '');
	const price = $derived(offer.kind === 'trial' ? formatPrice(offer.priceUsd) : '');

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

		{#if offer.kind === 'trial' && checkoutHref}
			<div class="offer-terms" data-testid="plan-trial-terms">
				<p class="offer-price">
					{offer.plan === 'annual'
						? m('planTrial.termsAnnual', { days: offer.days, price })
						: m('planTrial.termsMonthly', { days: offer.days, price })}
				</p>
				<p>{m('planTrial.firstCharge', { date })}</p>
				<p>{m('planTrial.cancel', { date })}</p>
				<p class="offer-quiet">{m('upgrade.priceNote')}</p>
			</div>
			<div class="offer-actions">
				<a
					class="btn btn-primary"
					href={checkoutHref}
					target="_blank"
					rel="noopener noreferrer"
					data-testid="plan-trial-start"
				>
					{m('planTrial.start', { days: offer.days })}
					<span class="visually-hidden">{m('planTrial.newTab')}</span>
				</a>
				<button class="btn btn-outline" type="button" onclick={dismiss} data-testid="plan-trial-dismiss">
					{m('planTrial.notNow')}
				</button>
			</div>
			<!-- App Store Guideline 3.1.2 wants the terms and the privacy policy
			     reachable beside an auto-renewing purchase, as the Pro page has them. -->
			<p class="offer-legal">
				<a href="/terms" target="_blank" rel="noopener noreferrer">{m('upgrade.termsLink')}</a>
				<span aria-hidden="true">·</span>
				<a href="/privacy" target="_blank" rel="noopener noreferrer">{m('upgrade.privacyLink')}</a>
				<span aria-hidden="true">·</span>
				<a href={upgradeHref} target="_blank" rel="noopener noreferrer">{m('upgrade.manageSubscription')}</a>
			</p>
		{:else}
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
		{/if}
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
	.offer-quiet,
	.offer-legal {
		font-size: 0.88rem;
		color: var(--color-text-secondary);
	}
	.offer-terms {
		display: flex;
		flex-direction: column;
		gap: var(--space-xs);
	}
	.offer-price {
		font-weight: 600;
	}
	.offer-actions {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-sm);
	}
	.offer-legal {
		display: flex;
		flex-wrap: wrap;
		gap: var(--space-xs);
	}
</style>
