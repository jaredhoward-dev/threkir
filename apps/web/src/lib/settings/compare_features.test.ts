import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import {
	COMPARE_SECTIONS,
	COMPARE_HEADLINE,
	EXPORTS_PER_HOUR,
	visibleSections,
	type CompareCell,
	type CompareFlag,
	type ProPerk,
} from './compare_features';
import { TIER_LIMITS } from '../coach/types';
import { CATALOGUE_LOADERS } from '../i18n/catalogues';

const HERE = new URL('.', import.meta.url).pathname;
const read = (rel: string) => readFileSync(resolve(HERE, rel), 'utf8');
const ROWS = COMPARE_SECTIONS.flatMap((s) => s.rows);
const ALL_ON: Record<CompareFlag, boolean> = { coach: true, routeGen: true, platePhoto: true };
const ALL_OFF: Record<CompareFlag, boolean> = { coach: false, routeGen: false, platePhoto: false };

const OTHER_COMPANY =
	/strava|garmin|komoot|whoop|polar|suunto|coros|fitbit|peloton|nike|runkeeper|google|apple|healthkit|health connect|samsung/i;

function isCell(v: CompareCell): boolean {
	return typeof v === 'number' ? Number.isInteger(v) && v >= 0 : v === 'yes' || v === 'no' || v === 'partial';
}

test('COMPARE_SECTIONS: every row has a valid free and Pro cell', () => {
	for (const row of ROWS) {
		assert.ok(isCell(row.free), `${row.name}: free`);
		assert.ok(isCell(row.pro), `${row.name}: pro`);
		assert.equal(typeof row.free, typeof row.pro, `${row.name} mixes a count with a support level`);
	}
});

test('COMPARE_SECTIONS: at least one row per section', () => {
	for (const section of COMPARE_SECTIONS) {
		assert.ok(section.rows.length > 0, `${section.title} has no rows`);
	}
});

test('COMPARE_SECTIONS: section titles and row names are unique', () => {
	const titles = COMPARE_SECTIONS.map((s) => s.title);
	assert.equal(new Set(titles).size, titles.length);
	const names = ROWS.map((r) => r.name);
	assert.equal(new Set(names).size, names.length);
});

test('COMPARE_SECTIONS: nothing in the data names another company', () => {
	for (const section of COMPARE_SECTIONS) {
		assert.doesNotMatch(section.title, OTHER_COMPANY, section.title);
		for (const row of section.rows) {
			assert.doesNotMatch(row.name, OTHER_COMPANY, row.name);
			if (row.note != null) assert.doesNotMatch(row.note, OTHER_COMPANY, `${row.name}: note`);
		}
	}
});

test('the page and every compare.* string name no other company, in every locale', async () => {
	assert.doesNotMatch(read('../../routes/compare/+page.svelte'), OTHER_COMPANY);
	for (const [locale, load] of Object.entries(CATALOGUE_LOADERS)) {
		const catalogue: Record<string, string> = await load();
		let seen = 0;
		for (const [key, value] of Object.entries(catalogue)) {
			if (!key.startsWith('compare.')) continue;
			seen += 1;
			assert.doesNotMatch(value, OTHER_COMPANY, `${locale} ${key}`);
		}
		assert.ok(seen > 0, `${locale} has no compare.* strings`);
	}
});

test('COMPARE_SECTIONS: Pro never includes less than free', () => {
	const rank = { no: 0, partial: 1, yes: 2 } as const;
	for (const row of ROWS) {
		if (typeof row.free === 'number' && typeof row.pro === 'number') {
			assert.ok(row.pro >= row.free, row.name);
		} else if (typeof row.free === 'string' && typeof row.pro === 'string') {
			assert.ok(rank[row.pro] >= rank[row.free], row.name);
		}
	}
});

test('a row where the tiers differ names its paywall perk, and a row where they match names none', () => {
	for (const row of ROWS) {
		if (row.free === row.pro) {
			assert.equal(row.perk, undefined, `${row.name} claims a perk but both tiers get the same`);
			assert.equal(row.free, 'yes', `${row.name} is the same on both tiers and not included: remove the row`);
		} else {
			assert.ok(row.perk, `${row.name} differs by tier with no perk from docs/features/paywall.md`);
			assert.equal(row.pro === 'no', false, `${row.name}: a perk Pro does not have`);
		}
	}
});

test('every perk the page lists is in the paywall doc, once, and each has its enforcement point', () => {
	// docs/features/paywall.md § Pro gates and perks is the registry. Each
	// perk is tied to the text that names it there and the file that enforces it.
	const paywall = read('../../../../../docs/features/paywall.md');
	const web = (rel: string) => resolve(HERE, '../..', rel);
	const PERKS: Record<ProPerk, { doc: RegExp; enforcedBy: string; pattern: RegExp }> = {
		ai_coach: {
			doc: /\| Higher AI Coach daily cap/,
			enforcedBy: web('lib/coach/handler.ts'),
			pattern: /dailyLimit/,
		},
		priority_processing: {
			doc: /\| Priority processing — coach context/,
			enforcedBy: web('lib/coach/types.ts'),
			pattern: /maxRunsLimit/,
		},
		route_describe: {
			doc: /\| AI route description \|/,
			enforcedBy: web('lib/routes/route_describe/handler.ts'),
			pattern: /is_pro/,
		},
		route_request: {
			doc: /\| AI route request/,
			enforcedBy: web('lib/routes/route_request/handler.ts'),
			pattern: /is_pro/,
		},
		route_generate: {
			doc: /\*\*Server-side route generation\*\*/,
			enforcedBy: web('lib/routes/generate/handler.ts'),
			pattern: /is_pro/,
		},
		plate_photo: {
			doc: /\| Plate-photo logger/,
			enforcedBy: web('lib/nutrition/plate_photo/handler.ts'),
			pattern: /is_pro/,
		},
		map_match_priority: {
			doc: /\| Priority map-matching \|/,
			enforcedBy: resolve(
				HERE,
				'../../../../backend/supabase/migrations/20260730_001_tier_aware_job_scheduling.sql',
			),
			pattern: /job_scheduled_at_for_user/,
		},
		export_rate: {
			doc: /\| Cloud export allowance/,
			enforcedBy: resolve(HERE, '../../../../backend/supabase/functions/export-data/index.ts'),
			pattern: /free 2\/h, pro 8\/h/,
		},
	};
	const listed = ROWS.filter((r) => r.perk).map((r) => r.perk as ProPerk);
	assert.deepEqual([...listed].sort(), Object.keys(PERKS).sort());
	for (const perk of listed) {
		const entry = PERKS[perk];
		assert.match(paywall, entry.doc, `${perk} is not in docs/features/paywall.md`);
		assert.match(readFileSync(entry.enforcedBy, 'utf8'), entry.pattern, `${perk}: enforcement point moved`);
	}
});

test('the figures a server enforces are read from its constants', () => {
	const byPerk = (perk: ProPerk) => ROWS.find((r) => r.perk === perk)!;
	assert.equal(byPerk('ai_coach').free, TIER_LIMITS.free.dailyLimit);
	assert.equal(byPerk('ai_coach').pro, TIER_LIMITS.pro.dailyLimit);
	assert.equal(byPerk('priority_processing').free, TIER_LIMITS.free.maxRunsLimit);
	assert.equal(byPerk('priority_processing').pro, TIER_LIMITS.pro.maxRunsLimit);
	assert.equal(byPerk('export_rate').free, EXPORTS_PER_HOUR.free);
	assert.equal(byPerk('export_rate').pro, EXPORTS_PER_HOUR.pro);
});

test('the Pro prices match the ones /settings/upgrade sells at', () => {
	const upgrade = read('../../routes/settings/upgrade/+page.svelte');
	assert.match(upgrade, new RegExp(`PRO_PRICE_MONTHLY_USD = ${COMPARE_HEADLINE.proMonthlyUsd};`));
	assert.match(upgrade, new RegExp(`PRO_PRICE_ANNUAL_USD = ${COMPARE_HEADLINE.proAnnualUsd};`));
});

test('the Terms price and named perks agree with the page', () => {
	const terms = read('../../routes/terms/+page.svelte').replace(/\s+/g, ' ');
	assert.ok(terms.includes(`US$${COMPARE_HEADLINE.proMonthlyUsd} per month`));
	assert.ok(terms.includes('<a href="/compare">/compare</a> page'));
	const sentence = terms.slice(terms.indexOf('unlocks the AI Coach'), terms.indexOf('<a href="/compare">'));
	assert.equal(
		sentence,
		"unlocks the AI Coach's higher daily message cap, AI route descriptions, server-side route generation, and the other features listed on the ",
		'the Terms name a Pro feature: check it is a row with a perk on /compare, then update this sentence',
	);
	for (const perk of ['ai_coach', 'route_describe', 'route_generate'] as const) {
		assert.ok(ROWS.some((r) => r.perk === perk), `the Terms name ${perk} and the page does not list it`);
	}
});

test('visibleSections: a perk the deploy has off is not listed, and nothing free is hidden', () => {
	const on = visibleSections(ALL_ON).flatMap((s) => s.rows);
	const off = visibleSections(ALL_OFF).flatMap((s) => s.rows);
	assert.equal(on.length, ROWS.length);
	assert.ok(off.every((r) => r.requires == null));
	assert.deepEqual(
		off.filter((r) => r.perk == null).map((r) => r.name),
		ROWS.filter((r) => r.perk == null).map((r) => r.name),
	);
	assert.ok(ROWS.every((r) => r.requires == null || r.perk != null), 'only a perk may depend on a flag');
	const coachOnly = visibleSections({ ...ALL_OFF, coach: true }).flatMap((s) => s.rows);
	assert.ok(coachOnly.some((r) => r.perk === 'ai_coach'));
	assert.ok(!coachOnly.some((r) => r.perk === 'route_generate' || r.perk === 'plate_photo'));
});

test('COMPARE_SECTIONS: no row claims live auto-pause, which the recorder does not have', () => {
	// docs/features/run_recording.md § Pause: manual only, moving time derived: the
	// clock runs continuously and moving time is derived after the run.
	for (const row of ROWS) assert.doesNotMatch(row.name, /auto-?pause/i, row.name);
});

test('COMPARE_SECTIONS: note field, if present, is non-empty', () => {
	for (const row of ROWS) {
		if (row.note != null) assert.ok(row.note.length > 0, `empty note on ${row.name}`);
	}
});
