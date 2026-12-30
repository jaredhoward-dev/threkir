import { localStore } from '../core/browser_storage.ts';
import type { ProStorefront } from '../billing/revenuecat_links.ts';

// The Pro offer a free runner sees while building a plan for a race (issue
// #1753): what to show, and the races the runner answered "Not now" for. Pure but for the two storage calls
// at the foot.

/** The most races a browser remembers a "Not now" for; the oldest drop first. */
export const PLAN_TRIAL_DISMISSED_MAX = 50;

export interface PlanTrialOfferInput {
	/** The signed-in runner's tier has been read. False while it is unknown. */
	tierKnown: boolean;
	isPro: boolean;
	/** The plan being built has a race day. */
	planIsForRace: boolean;
	/** The runner answered "Not now" for this race in this browser. */
	dismissed: boolean;
	storefront: ProStorefront;
}

/// `link`: Pro is sold, so the offer is a link to the page that says what Pro
/// adds and where to buy it. Web states no trial: its checkout grants none
/// (issue #1081).
export type PlanTrialOffer = { kind: 'none' } | { kind: 'link' };

/**
 * What a runner building a plan sees about Pro. Nothing for a Pro runner, an
 * unknown tier, a plan with no race, a dismissed race, or a deploy that sells
 * no Pro; otherwise the link.
 */
export function planTrialOffer(input: PlanTrialOfferInput): PlanTrialOffer {
	if (!input.tierKnown || input.isPro || !input.planIsForRace || input.dismissed) return { kind: 'none' };
	if (input.storefront === 'coming_soon') return { kind: 'none' };
	return { kind: 'link' };
}

/**
 * The race an offer was answered for: the calendar listing when the plan is
 * built from one, otherwise the race day. The plan has no id yet when the
 * offer shows, and the race is what makes it that plan.
 */
export function planTrialRaceKey(raceDateIso: string, raceListingId: string | null): string {
	return raceListingId ? `listing:${raceListingId}` : `date:${raceDateIso}`;
}

/**
 * The race the offer on the plan wizard is for, or null when the plan being
 * built has no race day. `wizardRaceDateIso` is the race day the wizard holds
 * now, whether a link brought it or the runner entered it there. The listing
 * only names the race while the wizard still holds the link's own day: a
 * runner who then enters another day is building for another race.
 */
export function planTrialRace(input: {
	wizardRaceDateIso: string | null;
	linkRaceDateIso: string | null;
	linkListingId: string | null;
}): { raceDateIso: string; raceListingId: string | null } | null {
	const date = input.wizardRaceDateIso;
	if (date === null || !/^\d{4}-\d{2}-\d{2}$/.test(date)) return null;
	return { raceDateIso: date, raceListingId: date === input.linkRaceDateIso ? input.linkListingId : null };
}

/** The stored list read back: keys only, each once, nothing else trusted. */
export function parseDismissedTrialOffers(stored: unknown): string[] {
	if (!Array.isArray(stored)) return [];
	const out: string[] = [];
	for (const key of stored) {
		if (typeof key === 'string' && key !== '' && !out.includes(key)) out.push(key);
	}
	return out.slice(-PLAN_TRIAL_DISMISSED_MAX);
}

/** `dismissed` with `raceKey` as its newest entry, capped at `PLAN_TRIAL_DISMISSED_MAX`. */
export function withDismissedTrialOffer(dismissed: readonly string[], raceKey: string): string[] {
	return [...dismissed.filter((key) => key !== raceKey), raceKey].slice(-PLAN_TRIAL_DISMISSED_MAX);
}

const KEY_PREFIX = 'run_app.plan_trial_offer_dismissed_v1';

export function planTrialStorageKey(userId: string): string {
	return `${KEY_PREFIX}:${userId}`;
}

/** The races `userId` answered "Not now" for in this browser; none when storage is unreadable. */
export function readDismissedTrialOffers(userId: string): string[] {
	try {
		const raw = localStore()?.getItem(planTrialStorageKey(userId)) ?? null;
		return raw === null ? [] : parseDismissedTrialOffers(JSON.parse(raw));
	} catch (_) {
		return [];
	}
}

/** Remembers the "Not now" for `raceKey`; returns the list either way, so the offer hides even when the write fails. */
export function dismissPlanTrialOffer(userId: string, raceKey: string): string[] {
	const next = withDismissedTrialOffer(readDismissedTrialOffers(userId), raceKey);
	try {
		localStore()?.setItem(planTrialStorageKey(userId), JSON.stringify(next));
	} catch (_) {
		// Storage is blocked or full: the offer stays hidden for this visit.
	}
	return next;
}
