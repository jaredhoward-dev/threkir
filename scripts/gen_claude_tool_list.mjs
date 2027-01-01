#!/usr/bin/env node
// The connector's tool list, written from the connector itself.
//
// Anthropic's directory shows a connector's tool names as part of its listing,
// and a change to them is a listing edit a reviewer approves, while the tools
// themselves deploy freely. So the owner needs one list to copy from that says
// which tools every runner is offered and which are built and switched off.
//
// The tools come from the server: test_tool_list.ts in
// apps/backend/supabase/functions/mcp/ asks it for tools/list with every flag
// on, and turns one flag off at a time to learn which flags each tool needs.
// Whether a flag is on comes from apps/backend/ops/prod_config.json, which is
// what the backend release applies to production.
//
// Write: `node scripts/gen_claude_tool_list.mjs` (needs deno and the
//        workspace's node_modules: `pnpm install --frozen-lockfile`)
// Check: `node scripts/gen_claude_tool_list.mjs --check` needs neither. It
//        holds integrations/claude/TOOLS.md and each tool's state in tools.json
//        to prod_config.json, the tool names to the registrations in the
//        sources, and every tool to the directory's review criteria. The
//        Deno test tool_list.test.ts holds tools.json to the server.
// CI:    the `parity-matrix` job, beside check_claude_plugin.mjs.
// Unit tests: `node --test scripts/gen_claude_tool_list.test.mjs`

import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

import { connectorTools } from './check_claude_plugin.mjs';

const REPO_ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const BACKEND = join(REPO_ROOT, 'apps', 'backend');
const LISTER = join('supabase', 'functions', 'mcp', 'test_tool_list.ts');
const PROD_CONFIG = join(BACKEND, 'ops', 'prod_config.json');
export const JSON_PATH = join(REPO_ROOT, 'integrations', 'claude', 'tools.json');
export const MD_PATH = join(REPO_ROOT, 'integrations', 'claude', 'TOOLS.md');

const COMMAND = 'node scripts/gen_claude_tool_list.mjs';
const CRITERIA_URL = 'https://claude.com/docs/connectors/building/review-criteria.md';
const AFTER_PUBLISHING_URL = 'https://claude.com/docs/connectors/building/after-publishing.md';
const CRITERIA_READ = '2026-12-28';
const NAME_MAX = 64;
const NAME = /^[a-z][a-z0-9_]*$/;
const SUMMARY_MAX = 160;
const HINTS = /** @type {const} */ (['readOnlyHint', 'destructiveHint', 'idempotentHint', 'openWorldHint']);

/** @typedef {'off' | 'testers' | 'new_accounts' | 'everyone'} State */
/** @typedef {{ name: string, title: string | null, description: string, annotations: Record<string, unknown>, flags: string[] }} ServedTool */
/** @typedef {{ name: string, title: string | null, summary: string, annotations: Record<string, unknown>, switches: string[], state: State }} ListedTool */
/** @typedef {{ generated_by: string, connector_enabled: boolean, switches: Record<string, State>, tools: ListedTool[] }} ToolList */
/** @typedef {{ feature_flags?: Record<string, { enabled?: boolean, testers?: boolean, new_accounts_from?: string | null }>, function_env?: Record<string, { enabled?: boolean }> }} ProdConfig */

const RANK = /** @type {const} */ ({ off: 0, testers: 1, new_accounts: 2, everyone: 3 });

/**
 * The first sentence of a description, cut at a word when it runs long.
 * @param {string} description
 */
export function summary(description) {
	const text = description.replace(/\s+/g, ' ').trim();
	const end = text.search(/[.:](?= |$)/);
	const first = end === -1 ? text : text.slice(0, end);
	if (first.length <= SUMMARY_MAX) return `${first}.`;
	return `${first.slice(0, first.lastIndexOf(' ', SUMMARY_MAX)).replace(/[,;]$/, '')} ...`;
}

/**
 * Who a switch is on for in production. A switch prod_config.json does not
 * name was never turned on there, and every connector switch starts off.
 * @param {ProdConfig} config
 * @param {string} name the `private.feature_flags` name, `mcp_` included
 * @returns {State}
 */
export function switchState(config, name) {
	const entry = config.feature_flags?.[name];
	if (entry?.enabled === true) return 'everyone';
	if (entry?.testers === true) return entry.new_accounts_from ? 'new_accounts' : 'testers';
	return 'off';
}

/**
 * @param {ServedTool[]} served
 * @param {ProdConfig} config
 * @returns {ToolList}
 */
export function buildList(served, config) {
	return withStates(
		served.map((t) => ({
			name: t.name,
			title: t.title,
			summary: summary(t.description),
			annotations: Object.fromEntries(HINTS.filter((h) => h in t.annotations).map((h) => [h, t.annotations[h]])),
			switches: t.flags.map((f) => `mcp_${f}`).sort(),
		})),
		config,
	);
}

/**
 * @param {Omit<ListedTool, 'state'>[]} tools
 * @param {ProdConfig} config
 * @returns {ToolList}
 */
export function withStates(tools, config) {
	const enabled = config.function_env?.MCP_CONNECTOR_ENABLED?.enabled === true;
	/** @type {Record<string, State>} */
	const switches = {};
	for (const name of [...new Set(tools.flatMap((t) => t.switches))].sort()) switches[name] = switchState(config, name);
	return {
		generated_by: COMMAND,
		connector_enabled: enabled,
		switches,
		tools: tools
			.map(({ name, title, summary, annotations, switches: needs }) => {
				/** @type {State} */
				let state = enabled ? 'everyone' : 'off';
				for (const s of needs) if (RANK[switches[s]] < RANK[state]) state = switches[s];
				return { name, title, summary, annotations, switches: needs, state };
			})
			.sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0)),
	};
}

/**
 * What the directory's review criteria say of every tool that a script can
 * check (CRITERIA_URL): a title, the read-only or destructive hint, and a name
 * of 64 characters or fewer. The name's characters are this repo's own rule.
 * @param {Pick<ListedTool, 'name' | 'title' | 'annotations'>[]} tools
 */
export function criteriaProblems(tools) {
	/** @type {string[]} */
	const problems = [];
	const seen = new Set();
	for (const t of tools) {
		if (seen.has(t.name)) problems.push(`${t.name}: listed twice`);
		seen.add(t.name);
		if (t.name.length > NAME_MAX) problems.push(`${t.name}: name is ${t.name.length} characters, the directory allows ${NAME_MAX}`);
		if (!NAME.test(t.name)) problems.push(`${t.name}: name must be lower-case words joined by underscores`);
		if (typeof t.title !== 'string' || t.title.trim() === '') problems.push(`${t.name}: has no title`);
		const { readOnlyHint, destructiveHint } = t.annotations;
		if (typeof readOnlyHint !== 'boolean') problems.push(`${t.name}: readOnlyHint is not set`);
		if (typeof destructiveHint !== 'boolean') problems.push(`${t.name}: destructiveHint is not set`);
		if (readOnlyHint === true && destructiveHint === true) problems.push(`${t.name}: is marked both read-only and destructive`);
	}
	return problems;
}

/** @param {ListedTool} t */
function kind(t) {
	if (t.annotations.readOnlyHint === true) return 'Reads';
	return t.annotations.destructiveHint === true ? 'Changes or deletes' : 'Adds';
}

/** @param {string | null} text */
const cell = (text) => (text ?? '').replace(/\\/g, '\\\\').replace(/\|/g, '\\|');

/**
 * @param {string} heading
 * @param {string} lead
 * @param {ListedTool[]} tools
 */
function section(heading, lead, tools) {
	if (tools.length === 0) return [];
	return [
		`## ${heading} (${tools.length})`,
		'',
		lead,
		'',
		'| Name | Title | What it does | Kind | Switches it needs |',
		'|---|---|---|---|---|',
		...tools.map(
			(t) =>
				`| \`${t.name}\` | ${cell(t.title)} | ${cell(t.summary)} | ${kind(t)} | ${t.switches.map((s) => `\`${s}\``).join(', ') || 'none'} |`,
		),
		'',
	];
}

/** @param {ToolList} list */
export function renderMarkdown(list) {
	/** @param {State} state */
	const of = (state) => list.tools.filter((t) => t.state === state);
	const adds = list.tools.filter((t) => t.annotations.readOnlyHint !== true && t.annotations.destructiveHint !== true);
	return [
		'# Threkir connector: tool list',
		'',
		`Generated by \`${COMMAND}\` from the connector's own tools and \`apps/backend/ops/prod_config.json\`. Do not edit by hand: CI fails when this file or \`tools.json\` differs from what the command writes.`,
		'',
		`The connector has ${list.tools.length} tools. ${
			list.connector_enabled ? 'It is on in production.' : 'It is off in production (`MCP_CONNECTOR_ENABLED`), so no tool is offered to anyone.'
		} A tool is offered to a runner only while every switch it needs is on for them.`,
		'',
		...section(
			'Live for everyone',
			'Every runner who connects is offered these. These are the names the directory listing should show.',
			of('everyone'),
		),
		...section(
			'On for new accounts and testers',
			'Offered to accounts created from the day in `prod_config.json`, and to tester accounts. Not for the directory listing yet.',
			of('new_accounts'),
		),
		...section(
			'On for testers only',
			'Offered only to tester accounts. Not for the directory listing yet.',
			of('testers'),
		),
		...section(
			'Built, switched off',
			'Deployed, and offered to nobody until a switch is turned on in `prod_config.json`. Not for the directory listing yet.',
			of('off'),
		),
		'## Updating the directory listing',
		'',
		`The tools deploy freely, but the tool names shown on the directory listing are listing details, changed with a listing edit that a reviewer approves ([after publishing](${AFTER_PUBLISHING_URL}), read ${CRITERIA_READ}). When a switch is turned on for everyone, or a live tool is added, renamed or removed, the owner edits the listing at claude.ai/directory/manage so it shows the names under "Live for everyone" above.`,
		'',
		'## Review criteria checked here',
		'',
		`From Anthropic's [connector pre-submission checklist](${CRITERIA_URL}), read ${CRITERIA_READ}, the command checks for every tool what a script can: a title, the read-only and destructive hints both set, and a name of ${NAME_MAX} characters or fewer. It also holds names to lower-case words joined by underscores, which is this repo's rule, not the checklist's.`,
		'',
		`The checklist asks for \`destructiveHint: true\` on "tools that modify or delete data". ${adds.length} tools marked "Adds" above set neither hint to true, because they only add something new or leave a request for the runner to approve, which the MCP specification calls not destructive (decisions § 3159). Whether a reviewer reads "modify" to cover them is not something a script can settle.`,
		'',
	].join('\n');
}

/** @param {ToolList} list */
export const renderJson = (list) => `${JSON.stringify(list, null, '\t')}\n`;

/**
 * What a committed list gets wrong, without asking the server.
 * @param {string} json the committed tools.json
 * @param {string} markdown the committed TOOLS.md
 * @param {ProdConfig} config
 * @param {Set<string>} registered every tool name the sources register
 */
export function checkCommitted(json, markdown, config, registered) {
	/** @type {ToolList} */
	const committed = JSON.parse(json);
	const expected = withStates(committed.tools, config);
	/** @type {string[]} */
	const problems = [];
	if (renderJson(expected) !== json) {
		const moved = expected.tools.filter((t, i) => committed.tools[i]?.name !== t.name || committed.tools[i]?.state !== t.state);
		problems.push(
			`tools.json disagrees with prod_config.json${moved.length > 0 ? ` (${moved.map((t) => `${t.name}: ${t.state}`).join(', ')})` : ' or is not in the form the command writes'}`,
		);
	}
	if (renderMarkdown(expected) !== markdown) problems.push('TOOLS.md is not what the command writes from tools.json and prod_config.json');
	const listed = new Set(committed.tools.map((t) => t.name));
	for (const name of [...registered].sort()) if (!listed.has(name)) problems.push(`${name}: registered by the connector, missing from tools.json`);
	for (const name of listed) if (!registered.has(name)) problems.push(`${name}: in tools.json, registered by no connector source`);
	return [...problems, ...criteriaProblems(committed.tools)];
}

/** @returns {ServedTool[]} */
function servedTools() {
	// Deno rewrites the lock's workspace section as a side effect of any run
	// (decisions § 706), so it is given a copy to check against and write to.
	const dir = mkdtempSync(join(tmpdir(), 'claude-tool-list-'));
	try {
		const lock = join(dir, 'deno.lock');
		copyFileSync(join(REPO_ROOT, 'deno.lock'), lock);
		const run = spawnSync('deno', ['run', '--no-check', `--lock=${lock}`, '--allow-read', '--allow-env', LISTER], {
			cwd: BACKEND,
			encoding: 'utf8',
			maxBuffer: 64 * 1024 * 1024,
		});
		if (run.error || run.status !== 0) {
			throw new Error(
				`could not list the connector's tools with deno: ${run.error?.message ?? run.stderr.trim()}\nIt needs deno on PATH and the workspace's node_modules (pnpm install --frozen-lockfile).`,
			);
		}
		return JSON.parse(run.stdout);
	} finally {
		rmSync(dir, { recursive: true, force: true });
	}
}

function main() {
	/** @type {ProdConfig} */
	const config = JSON.parse(readFileSync(PROD_CONFIG, 'utf8'));
	if (process.argv.includes('--check')) {
		const problems = checkCommitted(readFileSync(JSON_PATH, 'utf8'), readFileSync(MD_PATH, 'utf8'), config, connectorTools());
		for (const p of problems) console.error(`::error file=${relative(REPO_ROOT, JSON_PATH)}::${p}`);
		if (problems.length > 0) {
			console.error(`Regenerate with: ${COMMAND}`);
			process.exit(1);
		}
		console.log(`${relative(REPO_ROOT, JSON_PATH)} and ${relative(REPO_ROOT, MD_PATH)}: ok`);
		return;
	}
	const list = buildList(servedTools(), config);
	writeFileSync(JSON_PATH, renderJson(list));
	writeFileSync(MD_PATH, renderMarkdown(list));
	const problems = criteriaProblems(list.tools);
	for (const p of problems) console.error(`::error::${p}`);
	console.log(`wrote ${list.tools.length} tools to ${relative(REPO_ROOT, JSON_PATH)} and ${relative(REPO_ROOT, MD_PATH)}`);
	if (problems.length > 0) process.exit(1);
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) main();
