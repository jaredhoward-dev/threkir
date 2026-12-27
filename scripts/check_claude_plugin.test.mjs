import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { cpSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import {
	checkPlugin,
	frontMatter,
	connectorFields,
	connectorTools,
	connectorWords,
	MCP_DIR,
	pluginDirs,
	readmeWords,
	registeredTools,
	toolRefs,
	unknownNames,
} from './check_claude_plugin.mjs';

const TOOLS = connectorTools();

/** @param {(dir: string) => void} edit */
function withCopy(edit) {
	const [source] = pluginDirs();
	const dir = mkdtempSync(join(tmpdir(), 'claude-plugin-'));
	try {
		cpSync(source, dir, { recursive: true });
		edit(dir);
		return checkPlugin(dir, TOOLS);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
}

/** @param {string} dir @param {string} rel @param {(s: string) => string} f */
function rewrite(dir, rel, f) {
	const p = join(dir, rel);
	writeFileSync(p, f(readFileSync(p, 'utf8')));
}

test('the connector registers the read and write tools the skills rely on, from every file that registers one', () => {
	for (const t of [
		'get_weekly_totals',
		'list_recent_runs',
		'get_training_plan',
		'list_workout_sessions',
		'list_upcoming_races',
		'draft_plan_change',
		'save_plan_change',
		'undo_plan_change',
		'log_gym_workout',
		'undo_gym_workout',
		'log_manual_run',
		'undo_manual_run',
		'request_gym_workout_edit',
		'request_gym_workout_delete',
		'request_water_total',
		'request_saved_meal_edit',
		'list_waiting_changes',
		'mark_planned_workout',
		'add_water',
		'correct_added_water',
		'update_food_entry',
		'delete_food_entry',
	]) {
		assert.ok(TOOLS.has(t), t);
	}
	assert.ok(!TOOLS.has('move_planned_workout'), 'the old move tool is gone, so no skill may name it');
	const registering = readdirSync(MCP_DIR).filter(
		(f) => f.endsWith('.ts') && !f.endsWith('.test.ts') && registeredTools(readFileSync(join(MCP_DIR, f), 'utf8')).size > 0,
	);
	assert.ok(registering.length > 1, 'tools are registered in more than handler.ts');
});

test('a tool reference is any backticked name starting with a registered tool\'s first word, so a new verb needs no list', () => {
	const tools = new Set(['draft_plan_change', 'list_recent_runs']);
	const fields = new Set(['draft_id']);
	assert.deepEqual(toolRefs('Call `draft_plan_change`, then `draft_plan_changes`; pass `draft_id`, `workout_id` and `list_runs`.', tools, fields), [
		'draft_plan_change',
		'draft_plan_changes',
		'list_runs',
	]);
});

test('a skill naming an unregistered tool with a verb the old list lacked fails', () => {
	const errors = withCopy((d) =>
		rewrite(d, 'skills/race-week-taper-check/SKILL.md', (s) => s.replace('`save_plan_change`', '`save_plan_changes`')),
	);
	assert.ok(errors.some((e) => /race-week-taper-check.*`save_plan_changes`/.test(e)), errors.join('\n'));
});

test('every plugin in the tree passes', () => {
	const dirs = pluginDirs();
	assert.ok(dirs.length > 0);
	for (const dir of dirs) assert.deepEqual(checkPlugin(dir, TOOLS), [], dir);
});

test('the connector\'s argument names are fields, never tools', () => {
	const fields = connectorFields();
	for (const f of ['draft_id', 'change_id', 'workout_id']) assert.ok(fields.has(f), f);
	for (const t of TOOLS) assert.ok(!fields.has(t), `${t} is read as a field`);
});

test('a skill naming a tool the connector does not register fails, naming both', () => {
	const errors = withCopy((d) =>
		rewrite(d, 'skills/weekly-training-review/SKILL.md', (s) => s.replace('`get_weekly_totals`', '`get_week_totals`')),
	);
	assert.equal(errors.length, 1);
	assert.match(errors[0], /weekly-training-review.*`get_week_totals`/);
});

test('a renamed tool fails every skill that names it', () => {
	const tools = new Set(TOOLS);
	tools.delete('get_weekly_totals');
	const [dir] = pluginDirs();
	const errors = checkPlugin(dir, tools);
	assert.equal(errors.filter((e) => e.includes('get_weekly_totals')).length, 3);
});

test('an argument name is not read as a tool', () => {
	const errors = withCopy((d) => rewrite(d, 'skills/race-week-taper-check/SKILL.md', (s) => `${s}\nUse \`workout_id\` and \`days_per_week\`.\n`));
	assert.deepEqual(errors, []);
});

test('a backticked field or value the connector never uses fails, and one it uses passes', () => {
	const words = connectorWords();
	assert.deepEqual(unknownNames('Send `request_id` and `workout_ref`; read `restorable_until` and `withheld_heart_rate`.', words), ['workout_ref']);
	const errors = withCopy((d) =>
		rewrite(d, 'skills/log-a-workout/SKILL.md', (s) => s.replace('`distance_m` is in metres', '`distance_km` is in kilometres').replace('`set_count`', '`sets_logged`')),
	);
	assert.equal(errors.length, 1, errors.join('\n'));
	assert.match(errors[0], /log-a-workout.*`sets_logged`.*never use/);
});

test('the logging, fixing and tidy-up skills ship, and each names the tools its job needs', () => {
	const [dir] = pluginDirs();
	const fields = connectorFields();
	/** @type {Record<string, string[]>} */
	const needs = {
		'log-a-workout': ['log_gym_workout', 'log_manual_run', 'list_gym_workouts', 'list_recent_runs'],
		'fix-a-mistake': ['undo_gym_workout', 'undo_manual_run', 'request_gym_workout_edit', 'request_gym_workout_delete', 'list_waiting_changes', 'undo_plan_change'],
		'weekly-tidy-up': ['get_training_plan', 'list_food_log', 'get_nutrition_targets', 'mark_planned_workout', 'list_waiting_changes'],
	};
	for (const [skill, tools] of Object.entries(needs)) {
		const text = readFileSync(join(dir, 'skills', skill, 'SKILL.md'), 'utf8');
		const named = toolRefs(text, TOOLS, fields);
		for (const t of tools) assert.ok(named.includes(t), `${skill} does not name ${t}`);
		assert.match(text, /request_id/, `${skill} never mentions request_id, so a retry could log or ask twice`);
	}
	for (const skill of ['fix-a-mistake', 'weekly-tidy-up']) {
		assert.match(readFileSync(join(dir, 'skills', skill, 'SKILL.md'), 'utf8'), /Waiting for you/, `${skill} does not say where a request waits`);
	}
});

test('a skill whose front matter name is not its folder fails', () => {
	const errors = withCopy((d) =>
		rewrite(d, 'skills/race-week-taper-check/SKILL.md', (s) => s.replace('name: race-week-taper-check', 'name: taper')),
	);
	assert.match(errors.join('\n'), /front matter name "taper"/);
});

test('the manifest name, version and privacy URL are checked', () => {
	const errors = withCopy((d) =>
		rewrite(d, '.claude-plugin/plugin.json', (s) => {
			const m = JSON.parse(s);
			m.name = 'Threkir';
			m.version = 'one';
			delete m.privacyPolicyUrl;
			return JSON.stringify(m);
		}),
	);
	assert.equal(errors.length, 3, errors.join('\n'));
});

test('a reserved name fails', () => {
	const errors = withCopy((d) =>
		rewrite(d, '.claude-plugin/plugin.json', (s) => JSON.stringify({ ...JSON.parse(s), name: 'mcp' })),
	);
	assert.match(errors.join('\n'), /reserves/);
});

test('a connector URL that is not the mcp function over https fails', () => {
	const errors = withCopy((d) =>
		rewrite(d, '.mcp.json', (s) => s.replace(/https:\/\/[^"]+/, 'http://localhost:24321/functions/v1/mcp')),
	);
	assert.match(errors.join('\n'), /url must be https/);
});

test('a short README and an emoji fail', () => {
	const errors = withCopy((d) => writeFileSync(join(d, 'README.md'), '# Threkir\n\nShort. \u{1F3C3}\n'));
	assert.equal(errors.length, 2, errors.join('\n'));
});

test('readmeWords skips fenced code', () => {
	assert.equal(readmeWords('one two\n```\nthree four five\n```\nsix'), 3);
});

test('frontMatter reads name and description', () => {
	assert.deepEqual(frontMatter('---\nname: a\ndescription: b c\n---\nbody'), { name: 'a', description: 'b c' });
	assert.equal(frontMatter('no front matter'), null);
});
