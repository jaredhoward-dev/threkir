import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	PLAN_TRIAL_DISMISSED_MAX,
	parseDismissedTrialOffers,
	planTrialOffer,
	planTrialRace,
	planTrialRaceKey,
	planTrialStorageKey,
	withDismissedTrialOffer,
	type PlanTrialOfferInput,
} from './plan_trial_offer.ts';

const free: PlanTrialOfferInput = {
	tierKnown: true,
	isPro: false,
	planIsForRace: true,
	dismissed: false,
	storefront: 'checkout',
};

test('a free runner building a race plan is offered the link to Pro', () => {
	assert.deepEqual(planTrialOffer(free), { kind: 'link' });
	assert.deepEqual(planTrialOffer({ ...free, storefront: 'app_only' }), { kind: 'link' });
});

test('a Pro runner is never offered anything', () => {
	assert.deepEqual(planTrialOffer({ ...free, isPro: true }), { kind: 'none' });
});

test('nothing shows while the tier is unknown, so a Pro runner never sees a flash of it', () => {
	assert.deepEqual(planTrialOffer({ ...free, tierKnown: false }), { kind: 'none' });
});

test('a plan with no race is not offered Pro', () => {
	assert.deepEqual(planTrialOffer({ ...free, planIsForRace: false }), { kind: 'none' });
});

test('a dismissed race stays dismissed', () => {
	assert.deepEqual(planTrialOffer({ ...free, dismissed: true }), { kind: 'none' });
});

test('a deploy that sells no Pro shows nothing rather than a link to nothing', () => {
	assert.deepEqual(planTrialOffer({ ...free, storefront: 'coming_soon' }), { kind: 'none' });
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
