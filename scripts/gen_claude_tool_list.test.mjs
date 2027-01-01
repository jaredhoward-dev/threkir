import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';

import { connectorTools } from './check_claude_plugin.mjs';
import {
	buildList,
	checkCommitted,
	criteriaProblems,
	JSON_PATH,
	MD_PATH,
	renderJson,
	renderMarkdown,
	summary,
	switchState,
} from './gen_claude_tool_list.mjs';

const READ = { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false };
const CHANGE = { openWorldHint: false, idempotentHint: true, destructiveHint: true, readOnlyHint: false };
const SERVED = [
	{ name: 'log_food', title: 'Log food', description: 'Logs food. More.', annotations: { ...CHANGE, destructiveHint: false }, flags: ['food_write', 'food_log'] },
	{ name: 'list_runs', title: 'Runs', description: 'Lists runs: date and time.', annotations: READ, flags: [] },
	{ name: 'list_gear', title: 'Gear', description: 'Lists gear.', annotations: READ, flags: ['gear'] },
	{ name: 'set_goals', title: 'Set goals', description: 'Sets goals.', annotations: CHANGE, flags: ['goal_write'] },
];
const ON = { enabled: true };
/** @param {Record<string, { enabled?: boolean, testers?: boolean, new_accounts_from?: string }>} flags */
const config = (flags, connector = true) => ({ feature_flags: flags, function_env: { MCP_CONNECTOR_ENABLED: { enabled: connector } } });
const CONFIG = config({ mcp_food_log: ON, mcp_food_write: { enabled: false, testers: true }, mcp_gear: ON, mcp_goal_write: { enabled: false } });

/** @param {ReturnType<typeof buildList>} list */
const states = (list) => Object.fromEntries(list.tools.map((t) => [t.name, t.state]));

test('a switch is on for everyone, for testers, or off, and off when prod_config does not name it', () => {
	assert.equal(switchState(CONFIG, 'mcp_food_log'), 'everyone');
	assert.equal(switchState(CONFIG, 'mcp_food_write'), 'testers');
	const fromDay = config({ mcp_food_write: { enabled: false, testers: true, new_accounts_from: '2027-01-02' } });
	assert.equal(switchState(fromDay, 'mcp_food_write'), 'new_accounts');
	assert.equal(switchState(CONFIG, 'mcp_goal_write'), 'off');
	assert.equal(switchState(CONFIG, 'mcp_never_seeded'), 'off');
	assert.equal(switchState({}, 'mcp_food_log'), 'off');
});

test('a tool is as available as the least available switch it needs', () => {
	const list = buildList(SERVED, CONFIG);
	assert.deepEqual(states(list), { list_gear: 'everyone', list_runs: 'everyone', log_food: 'testers', set_goals: 'off' });
	assert.deepEqual(list.tools.map((t) => t.name), ['list_gear', 'list_runs', 'log_food', 'set_goals']);
	assert.deepEqual(list.tools[2].switches, ['mcp_food_log', 'mcp_food_write']);
	assert.deepEqual(Object.keys(list.tools[3].annotations), ['readOnlyHint', 'destructiveHint', 'idempotentHint', 'openWorldHint']);
});

test('with the connector off in production no tool is live', () => {
	const list = buildList(SERVED, config({ mcp_gear: ON }, false));
	assert.deepEqual(new Set(Object.values(states(list))), new Set(['off']));
	assert.match(renderMarkdown(list), /It is off in production/);
	assert.doesNotMatch(renderMarkdown(list), /## Live for everyone/);
});

test('the summary is the first sentence, cut at a word when long', () => {
	assert.equal(summary('Lists runs: date and time.'), 'Lists runs.');
	assert.equal(summary('Logs  food.\nMore.'), 'Logs food.');
	assert.equal(summary('Costs 1.5 units each. More.'), 'Costs 1.5 units each.');
	const long = summary(`${'word '.repeat(60)}end.`);
	assert.ok(long.length <= 164 && long.endsWith('word ...'), long);
});

test('the Markdown groups tools by who is offered them and escapes a pipe', () => {
	const served = [...SERVED, { name: 'get_x', title: 'A | B', description: 'X.', annotations: READ, flags: [] }];
	const md = renderMarkdown(buildList(served, CONFIG));
	assert.ok(md.indexOf('## Live for everyone (3)') < md.indexOf('## On for testers only (1)'));
	assert.ok(md.indexOf('## On for testers only (1)') < md.indexOf('## Built, switched off (1)'));
	assert.match(md, /\| `get_x` \| A \\\| B \| X\. \| Reads \| none \|/);
	assert.match(md, /\| `log_food` \| Log food \| Logs food\. \| Adds \| `mcp_food_log`, `mcp_food_write` \|/);
	assert.match(md, /\| `set_goals` \| Set goals \| Sets goals\. \| Changes or deletes \| `mcp_goal_write` \|/);
});

test('the review criteria a script can check', () => {
	const ok = { name: 'get_x', title: 'X', annotations: READ };
	assert.deepEqual(criteriaProblems([ok]), []);
	assert.deepEqual(criteriaProblems([ok, ok]), ['get_x: listed twice']);
	assert.deepEqual(criteriaProblems([{ ...ok, title: null }]), ['get_x: has no title']);
	assert.deepEqual(criteriaProblems([{ ...ok, title: ' ' }]), ['get_x: has no title']);
	assert.deepEqual(criteriaProblems([{ ...ok, annotations: { readOnlyHint: true } }]), ['get_x: destructiveHint is not set']);
	assert.deepEqual(criteriaProblems([{ ...ok, annotations: { destructiveHint: false } }]), ['get_x: readOnlyHint is not set']);
	assert.deepEqual(criteriaProblems([{ ...ok, annotations: { ...READ, destructiveHint: true } }]), [
		'get_x: is marked both read-only and destructive',
	]);
	assert.deepEqual(criteriaProblems([{ ...ok, name: 'getX' }]), ['getX: name must be lower-case words joined by underscores']);
	const long = `a${'_b'.repeat(32)}`;
	assert.deepEqual(criteriaProblems([{ ...ok, name: long }]), [`${long}: name is 65 characters, the directory allows 64`]);
	assert.deepEqual(criteriaProblems([{ ...ok, name: long.slice(0, 64) }]), []);
});

test('the committed check fails on a flipped switch, a hand edit, and a tool the list lacks or keeps', () => {
	const list = buildList(SERVED, CONFIG);
	const [json, md] = [renderJson(list), renderMarkdown(list)];
	const names = new Set(SERVED.map((t) => t.name));
	assert.deepEqual(checkCommitted(json, md, CONFIG, names), []);

	const flipped = config({ ...CONFIG.feature_flags, mcp_goal_write: ON });
	assert.deepEqual(checkCommitted(json, md, flipped, names), [
		'tools.json disagrees with prod_config.json (set_goals: everyone)',
		'TOOLS.md is not what the command writes from tools.json and prod_config.json',
	]);
	assert.deepEqual(checkCommitted(json, md.replace('Lists gear.', 'Lists shoes.'), CONFIG, names), [
		'TOOLS.md is not what the command writes from tools.json and prod_config.json',
	]);
	assert.deepEqual(checkCommitted(json, md, CONFIG, new Set([...names, 'get_new'])), [
		'get_new: registered by the connector, missing from tools.json',
	]);
	assert.deepEqual(checkCommitted(json, md, CONFIG, new Set([...names].filter((n) => n !== 'list_gear'))), [
		'list_gear: in tools.json, registered by no connector source',
	]);
	const untitled = buildList([{ ...SERVED[1], title: null }], CONFIG);
	assert.deepEqual(checkCommitted(renderJson(untitled), renderMarkdown(untitled), CONFIG, new Set(['list_runs'])), ['list_runs: has no title']);
});

test('the committed list passes against the tree', () => {
	const prod = JSON.parse(readFileSync(new URL('../apps/backend/ops/prod_config.json', import.meta.url), 'utf8'));
	const json = readFileSync(JSON_PATH, 'utf8');
	assert.deepEqual(checkCommitted(json, readFileSync(MD_PATH, 'utf8'), prod, connectorTools()), []);
	const tools = JSON.parse(json).tools;
	assert.ok(tools.length > 0);
	assert.ok(tools.some((/** @type {{ switches: string[] }} */ t) => t.switches.length === 0));
});
