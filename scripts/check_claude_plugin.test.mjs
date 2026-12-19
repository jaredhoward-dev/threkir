import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import {
	checkPlugin,
	frontMatter,
	HANDLER_PATH,
	pluginDirs,
	readmeWords,
	registeredTools,
} from './check_claude_plugin.mjs';

const TOOLS = registeredTools(readFileSync(HANDLER_PATH, 'utf8'));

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

test('handler.ts registers the read and write tools the skills rely on', () => {
	for (const t of ['get_weekly_totals', 'list_recent_runs', 'get_training_plan', 'list_workout_sessions', 'list_upcoming_races', 'move_planned_workout']) {
		assert.ok(TOOLS.has(t), t);
	}
});

test('every plugin in the tree passes', () => {
	const dirs = pluginDirs();
	assert.ok(dirs.length > 0);
	for (const dir of dirs) assert.deepEqual(checkPlugin(dir, TOOLS), [], dir);
});

test('a skill naming a tool handler.ts does not register fails, naming both', () => {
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
	assert.equal(errors.filter((e) => e.includes('get_weekly_totals')).length, 2);
});

test('an argument name is not read as a tool', () => {
	const errors = withCopy((d) => rewrite(d, 'skills/race-week-taper-check/SKILL.md', (s) => `${s}\nUse \`workout_id\` and \`days_per_week\`.\n`));
	assert.deepEqual(errors, []);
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
