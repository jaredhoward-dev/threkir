import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { dbError } from '../core/supabase_error';
import {
	anyCollectionScoped,
	challengeCollection,
	isParkChallengeMetric,
	isRetiredCollectionRefusal
} from './challenge_collection';

const collections = [
	{ id: 'a', title: 'National parks', slug: 'national-parks' },
	{ id: 'b', title: 'Virginia parks', slug: 'virginia' }
];

describe('isParkChallengeMetric', () => {
	it('admits the two park metrics only', () => {
		assert.equal(isParkChallengeMetric('parks'), true);
		assert.equal(isParkChallengeMetric('park_courses'), true);
		assert.equal(isParkChallengeMetric('distance'), false);
		assert.equal(isParkChallengeMetric('streak_days'), false);
	});
});

describe('isRetiredCollectionRefusal', () => {
	it('knows the server refusal by its name and nothing else', () => {
		assert.equal(isRetiredCollectionRefusal(dbError({ message: 'park_collection_retired', code: 'P0001' })), true);
		assert.equal(isRetiredCollectionRefusal(dbError({ message: 'host_club_not_allowed', code: '42501' })), false);
		assert.equal(isRetiredCollectionRefusal(new TypeError('Failed to fetch')), false);
		assert.equal(isRetiredCollectionRefusal('park_collection_retired'), false);
	});
});

describe('challengeCollection', () => {
	it('finds the scoped collection by id', () => {
		assert.equal(challengeCollection(collections, 'b')?.slug, 'virginia');
	});
	it('is null when unscoped', () => {
		assert.equal(challengeCollection(collections, null), null);
		assert.equal(challengeCollection(collections, undefined), null);
	});
	it('is null when the collection is not in the active list', () => {
		assert.equal(challengeCollection(collections, 'gone'), null);
	});
});

describe('anyCollectionScoped', () => {
	it('is true when one challenge carries a collection', () => {
		assert.equal(anyCollectionScoped([{ park_collection_id: null }, { park_collection_id: 'a' }]), true);
	});
	it('is false for an empty or unscoped list', () => {
		assert.equal(anyCollectionScoped([]), false);
		assert.equal(anyCollectionScoped([{ park_collection_id: null }]), false);
	});
});
