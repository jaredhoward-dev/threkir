#!/usr/bin/env node
// Writes the two notice stages' SQL into the pgTAP file that runs it
// (decisions § 3619). Run it after changing noticeDatesStatements or
// policyNoticesStage in ./lib/config_stages.mjs, or a fixture in
// ./lib/notice_stage_pgtap.mjs.
//
//   node scripts/prod_sync/gen_notice_stage_pgtap.mjs           rewrite the block
//   node scripts/prod_sync/gen_notice_stage_pgtap.mjs --check   exit 1 if it is stale

import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

import { SQL_TEST, withGeneratedBlock } from './lib/notice_stage_pgtap.mjs';

const file = fileURLToPath(new URL(`../../${SQL_TEST}`, import.meta.url));
const text = fs.readFileSync(file, 'utf8');
const next = withGeneratedBlock(text);
if (process.argv.includes('--check')) {
	if (next !== text) {
		console.error(`${SQL_TEST} does not hold the SQL the notice stages send; run node scripts/prod_sync/gen_notice_stage_pgtap.mjs`);
		process.exit(1);
	}
} else if (next !== text) {
	fs.writeFileSync(file, next);
	console.log(`wrote ${SQL_TEST}`);
}
