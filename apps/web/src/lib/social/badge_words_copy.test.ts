import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { BADGE_CATALOGUE, englishBadge } from './badges';
import { BADGE_WORDS } from '../../../../backend/supabase/functions/mcp/badge_words';

const MIGRATION = new URL(
	'../../../../backend/supabase/migrations/20280410130000_mcp_training_load_reads.sql',
	import.meta.url,
);

test("the connector's badge words are the app's English ones", () => {
	const app = Object.fromEntries(
		BADGE_CATALOGUE.map((b) => [
			b.id,
			Object.fromEntries(
				b.tiers.map((t) => {
					const words = englishBadge(b.id, t.tier)!;
					return [t.tier, [words.label, words.desc]];
				}),
			),
		]),
	);
	assert.deepEqual(BADGE_WORDS, app, 'copy the changed words into apps/backend/supabase/functions/mcp/badge_words.ts');
});

test('the thresholds mcp_badges_and_streaks judges a badge by are the catalogue\'s', () => {
	const sql = readFileSync(MIGRATION, 'utf8');
	const held = [...sql.matchAll(/\('(\w+)', '(bronze|silver|gold|platinum)', (\d+)\)/g)].map((m) => [m[1], m[2], Number(m[3])]);
	const fromRuns = ['distance_single', 'distance_lifetime', 'streak', 'pr'];
	const app = BADGE_CATALOGUE.filter((b) => fromRuns.includes(b.id)).flatMap((b) => b.tiers.map((t) => [b.id, t.tier, t.threshold]));
	assert.deepEqual(held, app);
	// Every other family is judged another way, so a new one needs a rule there.
	const others = BADGE_CATALOGUE.map((b) => b.id).filter((id) => !fromRuns.includes(id));
	assert.deepEqual(others.filter((id) => id !== 'plan_finisher' && !id.startsWith('park_')), []);
});
