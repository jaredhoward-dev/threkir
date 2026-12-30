import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	PLAN_TRIAL_DISMISSED_MAX,
	parseDismissedTrialOffers,
	planTrialOffer,
	planTrialRace,
	planTrialRaceKey,
	planTrialStorageKey,
	trialFirstChargeIso,
	withDismissedTrialOffer,
	type PlanTrialOfferInput,
} from './plan_trial_offer.ts';

const trial = { days: 14, priceUsd: 79.99, plan: 'annual' as const };

const free: PlanTrialOfferInput = {
	tierKnown: true,
	isPro: false,
	planIsForRace: true,
	dismissed: false,
	storefront: 'checkout',
	trial,
	todayIso: '2027-03-01',
};

test('a free runner building a race plan is offered the trial with its terms', () => {
	assert.deepEqual(planTrialOffer(free), {
		kind: 'trial',
		days: 14,
		priceUsd: 79.99,
		plan: 'annual',
		firstChargeIso: '2027-03-15',
	});
});

test('a Pro runner is never offered anything', () => {
	assert.deepEqual(planTrialOffer({ ...free, isPro: true }), { kind: 'none' });
	assert.deepEqual(planTrialOffer({ ...free, isPro: true, trial: null }), { kind: 'none' });
});

test('nothing shows while the tier is unknown, so a Pro runner never sees a flash of it', () => {
	assert.deepEqual(planTrialOffer({ ...free, tierKnown: false }), { kind: 'none' });
});

test('a plan with no race is not offered the trial', () => {
	assert.deepEqual(planTrialOffer({ ...free, planIsForRace: false }), { kind: 'none' });
});

test('a dismissed race stays dismissed', () => {
	assert.deepEqual(planTrialOffer({ ...free, dismissed: true }), { kind: 'none' });
	assert.deepEqual(planTrialOffer({ ...free, dismissed: true, trial: null }), { kind: 'none' });
});

test('with no trial configured the offer is the plain link, never invented terms', () => {
	assert.deepEqual(planTrialOffer({ ...free, trial: null }), { kind: 'link' });
});

test('a trial is never promised where this build cannot take the payment', () => {
	assert.deepEqual(planTrialOffer({ ...free, storefront: 'app_only' }), { kind: 'link' });
	assert.deepEqual(planTrialOffer({ ...free, storefront: 'app_only', trial: null }), { kind: 'link' });
});

test('a deploy that sells no Pro shows nothing rather than a link to nothing', () => {
	assert.deepEqual(planTrialOffer({ ...free, storefront: 'coming_soon' }), { kind: 'none' });
	assert.deepEqual(planTrialOffer({ ...free, storefront: 'coming_soon', trial: null }), { kind: 'none' });
});

test('unusable trial terms fall back to the link', () => {
	for (const bad of [
		{ ...trial, days: 0 },
		{ ...trial, days: -14 },
		{ ...trial, days: 7.5 },
		{ ...trial, days: Number.NaN },
		{ ...trial, priceUsd: 0 },
		{ ...trial, priceUsd: -1 },
		{ ...trial, priceUsd: Number.POSITIVE_INFINITY },
	]) {
		assert.deepEqual(planTrialOffer({ ...free, trial: bad }), { kind: 'link' }, JSON.stringify(bad));
	}
});

test('the monthly plan keeps its own price and plan', () => {
	const offer = planTrialOffer({ ...free, trial: { days: 7, priceUsd: 9.99, plan: 'monthly' } });
	assert.deepEqual(offer, {
		kind: 'trial',
		days: 7,
		priceUsd: 9.99,
		plan: 'monthly',
		firstChargeIso: '2027-03-08',
	});
});

test('the first charge is the trial length after the day it starts', () => {
	assert.equal(trialFirstChargeIso('2027-03-01', 14), '2027-03-15');
	assert.equal(trialFirstChargeIso('2027-03-01', 7), '2027-03-08');
});

test('the first charge crosses a month, a year and a leap day by the calendar', () => {
	assert.equal(trialFirstChargeIso('2027-01-25', 14), '2027-02-08');
	assert.equal(trialFirstChargeIso('2026-12-30', 14), '2027-01-13');
	assert.equal(trialFirstChargeIso('2028-02-20', 14), '2028-03-05');
	assert.equal(trialFirstChargeIso('2027-02-20', 14), '2027-03-06');
});

test('the first charge is a calendar day, not 24-hour blocks, across a clock change', () => {
	const before = process.env.TZ;
	try {
		for (const tz of ['America/New_York', 'Europe/Lisbon', 'Asia/Tokyo', 'Pacific/Auckland', 'UTC']) {
			process.env.TZ = tz;
			assert.equal(trialFirstChargeIso('2027-03-07', 14), '2027-03-21', tz);
			assert.equal(trialFirstChargeIso('2027-10-25', 14), '2027-11-08', tz);
		}
	} finally {
		if (before === undefined) delete process.env.TZ;
		else process.env.TZ = before;
	}
});

test('a race is keyed by its calendar listing when it has one, else by its day', () => {
	assert.equal(planTrialRaceKey('2027-06-06', 'abc'), 'listing:abc');
	assert.equal(planTrialRaceKey('2027-06-06', null), 'date:2027-06-06');
	assert.notEqual(planTrialRaceKey('2027-06-06', null), planTrialRaceKey('2027-06-13', null));
});

test('a stored list keeps only its strings, each once', () => {
	assert.deepEqual(parseDismissedTrialOffers(['a', 'b', 'a', '', 3, null, { x: 1 }]), ['a', 'b']);
});

test('anything that is not a list reads as nothing dismissed', () => {
	for (const bad of [null, undefined, 'a', 3, { a: true }]) {
		assert.deepEqual(parseDismissedTrialOffers(bad), []);
	}
});

test('a dismissal goes last and an earlier copy of it is dropped', () => {
	assert.deepEqual(withDismissedTrialOffer(['a', 'b'], 'c'), ['a', 'b', 'c']);
	assert.deepEqual(withDismissedTrialOffer(['a', 'b'], 'a'), ['b', 'a']);
});

test('the list is capped and drops the oldest first', () => {
	const full = Array.from({ length: PLAN_TRIAL_DISMISSED_MAX }, (_, i) => `k${i}`);
	const next = withDismissedTrialOffer(full, 'new');
	assert.equal(next.length, PLAN_TRIAL_DISMISSED_MAX);
	assert.equal(next[0], 'k1');
	assert.equal(next.at(-1), 'new');
	assert.equal(parseDismissedTrialOffers([...full, 'extra']).length, PLAN_TRIAL_DISMISSED_MAX);
});

test('each account has its own list', () => {
	assert.notEqual(planTrialStorageKey('u1'), planTrialStorageKey('u2'));
});

test('a race entered in the wizard is offered for by its day', () => {
	const race = planTrialRace({ wizardRaceDateIso: '2027-06-06', linkRaceDateIso: null, linkListingId: null });
	assert.deepEqual(race, { raceDateIso: '2027-06-06', raceListingId: null });
	assert.equal(planTrialRaceKey(race!.raceDateIso, race!.raceListingId), 'date:2027-06-06');
});

test("a race from a calendar link keeps the listing's key while the wizard holds its day", () => {
	const race = planTrialRace({ wizardRaceDateIso: '2027-06-06', linkRaceDateIso: '2027-06-06', linkListingId: 'L1' });
	assert.deepEqual(race, { raceDateIso: '2027-06-06', raceListingId: 'L1' });
	assert.equal(planTrialRaceKey(race!.raceDateIso, race!.raceListingId), 'listing:L1');
});

test("another day entered in the wizard is another race, not the link's listing", () => {
	const race = planTrialRace({ wizardRaceDateIso: '2027-06-13', linkRaceDateIso: '2027-06-06', linkListingId: 'L1' });
	assert.deepEqual(race, { raceDateIso: '2027-06-13', raceListingId: null });
});

test('a wizard with no race day, or one that does not read as a day, has no race to offer for', () => {
	assert.equal(planTrialRace({ wizardRaceDateIso: null, linkRaceDateIso: '2027-06-06', linkListingId: 'L1' }), null);
	assert.equal(planTrialRace({ wizardRaceDateIso: 'June', linkRaceDateIso: null, linkListingId: null }), null);
});
