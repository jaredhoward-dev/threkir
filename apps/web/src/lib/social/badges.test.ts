import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	BADGE_CATALOGUE,
	TIER_ORDER,
	badgeFamily,
	badgeWords,
	englishBadge,
	evaluateBadges,
	tierFor,
	type BadgeInput,
	type BadgeTranslate,
} from './badges';
import { en } from '../i18n/locales/en';
import { messages as fr } from '../i18n/locales/fr';

const ZERO: BadgeInput = {
	longestRunM: 0,
	lifetimeDistanceM: 0,
	bestStreakDays: 0,
	prCount: 0,
	completedPlanCount: 0,
	parkCourseCount: 0,
	completeParkCount: 0,
	passportRegionCount: 0,
	parkMonthCount: 0,
	parkCollectionPercents: {},
	parkLocalCount: 0,
};

function earned(input: Partial<BadgeInput>) {
	return evaluateBadges({ ...ZERO, ...input });
}

function find(input: Partial<BadgeInput>, badgeKey: string) {
	return earned(input).find((e) => e.badgeKey === badgeKey);
}

test('no milestones → no badges', () => {
	assert.deepEqual(evaluateBadges(ZERO), []);
});

test('catalogue ids are unique and tiers ascend by threshold', () => {
	const ids = new Set<string>();
	for (const b of BADGE_CATALOGUE) {
		assert.equal(ids.has(b.id), false, `duplicate id ${b.id}`);
		ids.add(b.id);
		for (let i = 1; i < b.tiers.length; i++) {
			assert.ok(
				b.tiers[i].threshold > b.tiers[i - 1].threshold,
				`${b.id} tiers not ascending`,
			);
			assert.ok(
				TIER_ORDER.indexOf(b.tiers[i].tier) > TIER_ORDER.indexOf(b.tiers[i - 1].tier),
				`${b.id} tier order wrong`,
			);
		}
	}
});

test('single-run distance: 5k earns bronze, exact boundary inclusive', () => {
	const e = find({ longestRunM: 5000 }, 'distance_single');
	assert.equal(e?.tier, 'bronze');
	assert.equal(e?.valueNum, 5000);
});

test('single-run distance: just under 5k earns nothing', () => {
	assert.equal(find({ longestRunM: 4999 }, 'distance_single'), undefined);
});

test('single-run distance: marathon earns gold, not also bronze/silver', () => {
	const all = earned({ longestRunM: 42195 });
	const single = all.filter((e) => e.badgeKey === 'distance_single');
	assert.equal(single.length, 1);
	assert.equal(single[0].tier, 'gold');
});

test('single-run distance: 50k+ earns platinum (ultra)', () => {
	assert.equal(find({ longestRunM: 60000 }, 'distance_single')?.tier, 'platinum');
});

test('lifetime distance: 100km bronze, 1000km gold', () => {
	assert.equal(find({ lifetimeDistanceM: 100000 }, 'distance_lifetime')?.tier, 'bronze');
	assert.equal(find({ lifetimeDistanceM: 1_000_000 }, 'distance_lifetime')?.tier, 'gold');
});

test('lifetime distance: 5000km platinum is the cap', () => {
	assert.equal(find({ lifetimeDistanceM: 9_000_000 }, 'distance_lifetime')?.tier, 'platinum');
});

test('streak: 7 days bronze, 30 silver, 100 gold, 365 platinum', () => {
	assert.equal(find({ bestStreakDays: 7 }, 'streak')?.tier, 'bronze');
	assert.equal(find({ bestStreakDays: 30 }, 'streak')?.tier, 'silver');
	assert.equal(find({ bestStreakDays: 100 }, 'streak')?.tier, 'gold');
	assert.equal(find({ bestStreakDays: 365 }, 'streak')?.tier, 'platinum');
});

test('streak: 6 days earns nothing', () => {
	assert.equal(find({ bestStreakDays: 6 }, 'streak'), undefined);
});

test('pr: first PR bronze, 3 silver, all-5 gold', () => {
	assert.equal(find({ prCount: 1 }, 'pr')?.tier, 'bronze');
	assert.equal(find({ prCount: 3 }, 'pr')?.tier, 'silver');
	assert.equal(find({ prCount: 5 }, 'pr')?.tier, 'gold');
});

test('plan finisher: 1 bronze, 3 silver, 10 gold', () => {
	assert.equal(find({ completedPlanCount: 1 }, 'plan_finisher')?.tier, 'bronze');
	assert.equal(find({ completedPlanCount: 3 }, 'plan_finisher')?.tier, 'silver');
	assert.equal(find({ completedPlanCount: 10 }, 'plan_finisher')?.tier, 'gold');
});

test('park course families award the highest tier met', () => {
	assert.equal(find({ parkCourseCount: 12 }, 'park_courses')?.tier, 'gold');
	assert.equal(find({ completeParkCount: 3 }, 'park_complete')?.tier, 'silver');
	assert.equal(find({ passportRegionCount: 1 }, 'park_passport')?.tier, 'bronze');
	assert.equal(find({ parkCourseCount: 1 }, 'park_courses')?.sourceKind, 'segment');
});

test('park course families are absent at zero', () => {
	assert.equal(earned({ longestRunM: 5000 }).some((e) => e.badgeKey.startsWith('park_')), false);
});

test('park months: 3 bronze, 6 silver, 12 gold, 24 platinum, nothing below 3', () => {
	assert.equal(find({ parkMonthCount: 2 }, 'park_months'), undefined);
	assert.equal(find({ parkMonthCount: 3 }, 'park_months')?.tier, 'bronze');
	assert.equal(find({ parkMonthCount: 6 }, 'park_months')?.tier, 'silver');
	assert.equal(find({ parkMonthCount: 12 }, 'park_months')?.tier, 'gold');
	assert.equal(find({ parkMonthCount: 24 }, 'park_months')?.tier, 'platinum');
	assert.equal(find({ parkMonthCount: 3 }, 'park_months')?.sourceKind, 'segment');
});

test('park local: 1 bronze, 3 silver, 5 gold, nothing at zero', () => {
	assert.equal(find({ parkLocalCount: 0 }, 'park_local'), undefined);
	assert.equal(find({ parkLocalCount: 1 }, 'park_local')?.tier, 'bronze');
	assert.equal(find({ parkLocalCount: 3 }, 'park_local')?.tier, 'silver');
	assert.equal(find({ parkLocalCount: 5 }, 'park_local')?.tier, 'gold');
	assert.equal(find({ parkLocalCount: 20 }, 'park_local')?.tier, 'gold');
	assert.equal(find({ parkLocalCount: 1 }, 'park_local')?.sourceKind, 'segment');
});

test('park passport tops out at gold', () => {
	assert.equal(find({ passportRegionCount: 50 }, 'park_passport')?.tier, 'gold');
});

test('a maxed-out user earns one badge per family at the top tier', () => {
	const all = earned({
		longestRunM: 100000,
		lifetimeDistanceM: 6_000_000,
		bestStreakDays: 400,
		prCount: 5,
		completedPlanCount: 12,
		parkCourseCount: 30,
		completeParkCount: 10,
		passportRegionCount: 10,
		parkMonthCount: 30,
		parkCollectionPercents: { 'us-national-parks': 100 },
		parkLocalCount: 8,
	});
	assert.equal(all.length, BADGE_CATALOGUE.length);
	for (const b of BADGE_CATALOGUE) {
		const e = all.filter((x) => badgeFamily(x.badgeKey) === b.id);
		assert.equal(e.length, 1, `${b.id} should appear once`);
	}
	assert.equal(all.find((e) => e.badgeKey === 'distance_single')?.tier, 'platinum');
	assert.equal(all.find((e) => e.badgeKey === 'pr')?.tier, 'gold');
});

test('output order follows catalogue order', () => {
	const all = earned({
		longestRunM: 5000,
		lifetimeDistanceM: 100000,
		bestStreakDays: 7,
		prCount: 1,
		completedPlanCount: 1,
		parkCourseCount: 1,
		completeParkCount: 1,
		passportRegionCount: 1,
		parkMonthCount: 3,
		parkCollectionPercents: { 'virginia-parks': 25 },
		parkLocalCount: 1,
	});
	assert.deepEqual(
		all.map((e) => badgeFamily(e.badgeKey)),
		BADGE_CATALOGUE.map((b) => b.id),
	);
});

test('park collection: 25 bronze, 50 silver, 75 gold, 100 platinum, one award per collection', () => {
	const pct = (n: number) => find({ parkCollectionPercents: { 'us-national-parks': n } }, 'park_collection:us-national-parks');
	assert.equal(pct(24), undefined);
	assert.equal(pct(25)?.tier, 'bronze');
	assert.equal(pct(50)?.tier, 'silver');
	assert.equal(pct(75)?.tier, 'gold');
	assert.equal(pct(100)?.tier, 'platinum');
	assert.equal(pct(80)?.valueNum, 80);
	assert.equal(pct(25)?.sourceKind, 'segment');
	const two = earned({ parkCollectionPercents: { 'us-national-parks': 50, 'virginia-parks': 100 } });
	assert.deepEqual(
		two.map((e) => [e.badgeKey, e.tier]),
		[
			['park_collection:us-national-parks', 'silver'],
			['park_collection:virginia-parks', 'platinum'],
		],
	);
	assert.equal(find({ parkCollectionPercents: {} }, 'park_collection'), undefined);
});

test('a stored park_collection award resolves through its family', () => {
	assert.equal(badgeFamily('park_collection:us-national-parks'), 'park_collection');
	assert.equal(badgeFamily('streak'), 'streak');
	assert.equal(tierFor('park_collection:us-national-parks', 'bronze')?.threshold, 25);
	assert.equal(tierFor('park_collection', 'gold')?.threshold, 75);
	const t: BadgeTranslate = (key) => en[key] ?? key;
	assert.equal(badgeWords('park_collection:virginia-parks', 'gold', t, 'km', 'en')?.label, 'Three quarters of a collection');
	assert.equal(englishBadge('park_collection:virginia-parks', 'platinum')?.desc, 'Ran a park course in every park of a park collection');
	assert.equal(englishBadge('park_collection:virginia-parks', 'platinum')?.icon, 'workspace_premium');
});

test('tierFor resolves a stored award to its catalogue tier', () => {
	const t = tierFor('streak', 'gold');
	assert.equal(t?.threshold, 100);
	assert.equal(tierFor('nope', 'bronze'), null);
	assert.equal(tierFor('streak', 'platinum')?.threshold, 365);
});

// Mirrored by the badgeWords cases in apps/mobile_android/test/badge_grid_test.dart.
function translator(dict: Record<string, string>): BadgeTranslate {
	return (key, params) =>
		dict[key].replace(/\{(\w+)\}/g, (whole, name: string) => (params?.[name] == null ? whole : String(params[name])));
}

test('badgeWords: a distance badge names its threshold in the reader\'s unit', () => {
	const tEn = translator(en);
	assert.equal(badgeWords('distance_single', 'gold', tEn, 'km', 'en')?.desc, 'Ran 42.2 km in a single run');
	assert.equal(badgeWords('distance_single', 'gold', tEn, 'mi', 'en')?.desc, 'Ran 26.2 mi in a single run');
	assert.equal(badgeWords('distance_single', 'bronze', tEn, 'mi', 'en')?.desc, 'Ran 3.1 mi in a single run');
	assert.equal(badgeWords('distance_lifetime', 'gold', tEn, 'km', 'en')?.label, '1,000 km club');
	assert.equal(badgeWords('distance_lifetime', 'gold', tEn, 'mi', 'en')?.label, '621 mi club');
	assert.equal(badgeWords('distance_lifetime', 'platinum', tEn, 'mi', 'en')?.desc, '3,107 mi logged all-time');
});

test('badgeWords: other families take no distance, and an unknown award is null', () => {
	const tEn = translator(en);
	assert.deepEqual(badgeWords('streak', 'bronze', tEn, 'mi', 'en'), {
		label: en['badges.streak7.label'],
		desc: en['badges.streak7.desc'],
		icon: 'local_fire_department',
	});
	assert.equal(badgeWords('nope', 'bronze', tEn, 'km'), null);
	assert.equal(badgeWords('streak', 'platinum', tEn, 'km')?.icon, 'whatshot');
});

test('badgeWords: the number follows the reader\'s locale', () => {
	assert.equal(badgeWords('distance_lifetime', 'gold', translator(fr), 'km', 'fr')?.label, 'Club des 1\u202f000 km');
});

test('englishBadge: the crawler-facing words are English and metric', () => {
	assert.equal(englishBadge('distance_single', 'silver')?.desc, 'Ran 21.1 km in a single run');
	assert.equal(englishBadge('distance_lifetime', 'bronze')?.label, '100 km club');
	assert.equal(englishBadge('nope', 'gold'), null);
});
