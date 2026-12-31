// The notice stages' SQL lives once, in ./config_stages.mjs, and the pgTAP
// file that runs it holds a generated block of it (decisions § 3619). These
// fail when the block is stale, when a statement of either stage is written
// into that file by hand, or when the file stops running what the block holds.
// Run: node --test scripts/prod_sync/lib/notice_stage_pgtap.test.mjs

import assert from 'node:assert/strict';
import fs from 'node:fs';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import { noticeDatesStage, policyNoticesStage } from './config_stages.mjs';
import { BEGIN, DATES_FIXTURES, END, SQL_TEST, committedBlock, generatedBlock, stageStatements, withGeneratedBlock } from './notice_stage_pgtap.mjs';

const text = fs.readFileSync(fileURLToPath(new URL(`../../../${SQL_TEST}`, import.meta.url)), 'utf8');
const block = committedBlock(text) ?? '';
const outside = text.replace(block, '');

test('the pgTAP file holds exactly the SQL the stages build', () => {
	assert.notEqual(block, '', `${SQL_TEST} has lost its GENERATED block`);
	assert.equal(block, generatedBlock(), 'stale: run node scripts/prod_sync/gen_notice_stage_pgtap.mjs');
	assert.equal(withGeneratedBlock(text), text);
	assert.equal(text.split(BEGIN).length, 2, 'one block');
	assert.equal(text.split(END).length, 2, 'one block');
});

test('the statements in the block are the scripts the release sends, cut at no other place', () => {
	const rows = stageStatements();
	for (const [fixture, config] of Object.entries(DATES_FIXTURES)) {
		const joined = rows.filter(([stage, f]) => stage === 'notice-dates' && f === fixture).map(([, , , s]) => s).join('');
		assert.equal(joined, noticeDatesStage(config).sql, fixture);
	}
	assert.deepEqual(rows.filter(([stage]) => stage === 'policy-notices').map(([, , , s]) => s), [policyNoticesStage().sql]);
	const dated = Object.values(DATES_FIXTURES).filter((c) => noticeDatesStage(c).sql?.includes('policy_notices'));
	assert.ok(dated.length >= 2 && dated.length < Object.keys(DATES_FIXTURES).length, 'the fixtures cover a file with dates and one without');
});

test('no statement of either stage is written into the pgTAP file by hand', () => {
	const lines = new Set(
		stageStatements()
			.flatMap(([, , , s]) => s.split('\n'))
			.map((l) => l.trim())
			.filter((l) => l.length >= 12),
	);
	assert.ok(lines.size > 20);
	const copied = outside.split('\n').filter((l) => lines.has(l.trim()));
	assert.deepEqual(copied, [], 'the test must run the generated statements, not its own copy');
	assert.doesNotMatch(outside, /create\s+temp(orary)?\s+table\s+prod_config_notice_dates|\$notice_dates\$|cross join lateral/i);
});

test('every statement in the block is run by the file, up to the one it expects to raise', () => {
	/** @type {Map<string, number>} */
	const raises = new Map();
	for (const m of outside.matchAll(/throws_ok\(\s*pg_temp\.stage_statement\('([a-z_]+)', (\d+)\)/g)) raises.set(m[1], Number(m[2]));
	assert.ok(raises.size >= 2, 'the refusals are pinned');
	let ran = 0;
	for (const [, fixture, seq] of stageStatements()) {
		if (seq > (raises.get(fixture) ?? Infinity)) continue;
		assert.ok(outside.includes(`pg_temp.stage_statement('${fixture}', ${seq})`), `${fixture} ${seq} is never run`);
		ran++;
	}
	assert.ok(ran > raises.size * 2, 'and a passing run reaches its last statement');
});

test('a change to either stage makes the committed block stale', () => {
	for (const [, , , statement] of stageStatements()) {
		assert.ok(block.includes(`$stage_sql$${statement}$stage_sql$`));
	}
	assert.throws(() => withGeneratedBlock(outside), /no GENERATED block/);
});
