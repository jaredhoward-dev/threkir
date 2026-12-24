#!/usr/bin/env node
// Guardrail: the Claude plugin under integrations/claude/ stays installable
// and its skills only name connector tools that exist.
//
// A skill is prose Claude follows, so a renamed or removed connector tool
// leaves it calling something that is not there, and nothing else notices: the
// skill still loads and Claude says the tool is missing in front of the runner.
// The tools are registered across several files in
// apps/backend/supabase/functions/mcp/, so every non-test .ts file there is
// read. A backticked name in a SKILL.md is a tool reference when its first word
// is the first word of some registered tool (draft_, save_, undo_ ... come from
// the registrations, not from a list kept here) and it is not a field: a name
// the connector's sources use as an object key, such as an argument
// (`draft_id`) or a reply field, is never read as a tool, while
// `draft_plan_changes` is caught as a misspelling. Every other backticked
// snake_case name must be a word the connector's sources use somewhere (an
// argument, a reply field or a value such as `withheld_heart_rate`), so a skill
// cannot tell Claude to send or read a field the connector does not have
// (decisions § 3249).
//
// It also checks what Anthropic's directory blocks on and `claude plugin
// validate` does not: the manifest's name and required fields, a README of at
// least 40 words outside code blocks, a license, an https connector URL, and
// skill front matter whose name matches its folder (decisions § 3049).
//
// Run: `node scripts/check_claude_plugin.mjs`
// CI:  the `parity-matrix` job in .github/workflows/ci.yml, ungated on
//      `needs.changes.outputs.code`, because a SKILL.md edit is what the
//      `changes` filter calls a docs-only diff.
// Unit tests: `node --test scripts/check_claude_plugin.test.mjs`

import { existsSync, readdirSync, readFileSync, realpathSync, statSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const REPO_ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
export const PLUGINS_DIR = join(REPO_ROOT, 'integrations', 'claude');
export const MCP_DIR = join(REPO_ROOT, 'apps', 'backend', 'supabase', 'functions', 'mcp');

const NAME = /^[a-z0-9](?:[a-z0-9-]{0,62}[a-z0-9])?$/;
const RESERVED = new Set(['claude', 'anthropic', 'official', 'plugin', 'mcp', 'test']);
const SEMVER = /^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/;
const BACKTICKED = /`([a-z][a-z0-9]*_[a-z0-9_]+)`/g;
const SYSTEM_FILES = new Set(['.DS_Store', 'Thumbs.db', 'desktop.ini', '__MACOSX']);
const PICTOGRAPH = /\p{Extended_Pictographic}/u;

/** @param {string} source */
export function registeredTools(source) {
	return new Set([...source.matchAll(/registerTool\(\s*'([a-z0-9_]+)'/g)].map((m) => m[1]));
}

/** @param {string} dir */
function connectorSources(dir) {
	return readdirSync(dir)
		.filter((f) => f.endsWith('.ts') && !f.endsWith('.test.ts'))
		.map((f) => readFileSync(join(dir, f), 'utf8'));
}

/** Every tool the connector registers, from each non-test source file in `dir`. */
export function connectorTools(dir = MCP_DIR) {
	/** @type {Set<string>} */
	const tools = new Set();
	for (const src of connectorSources(dir)) for (const t of registeredTools(src)) tools.add(t);
	return tools;
}

/** The snake_case object keys in the connector's sources, tool names aside: argument and reply field names. */
export function connectorFields(dir = MCP_DIR) {
	/** @type {Set<string>} */
	const fields = new Set();
	for (const src of connectorSources(dir)) {
		for (const m of src.matchAll(/(?:^|[\s{,(])'?([a-z][a-z0-9]*_[a-z0-9_]+)'?\??:/gm)) fields.add(m[1]);
	}
	for (const t of connectorTools(dir)) fields.delete(t);
	return fields;
}

/** Every snake_case word in the connector's sources: tools, arguments, reply fields and values. */
export function connectorWords(dir = MCP_DIR) {
	/** @type {Set<string>} */
	const words = new Set();
	for (const src of connectorSources(dir)) {
		for (const m of src.matchAll(/[a-z][a-z0-9]*_[a-z0-9_]+/g)) words.add(m[0]);
	}
	return words;
}

/**
 * The backticked snake_case names in a skill's text that the connector's sources never use.
 * @param {string} text
 * @param {Set<string>} words
 */
export function unknownNames(text, words) {
	return [...new Set([...text.matchAll(BACKTICKED)].map((m) => m[1]))].filter((n) => !words.has(n));
}

/**
 * The tool names a skill's text refers to: backticked snake_case words whose
 * first word starts some registered tool, less the connector's field names.
 * @param {string} text
 * @param {Set<string>} tools
 * @param {Set<string>} [fields]
 */
export function toolRefs(text, tools, fields = new Set()) {
	const verbs = new Set([...tools].map((t) => t.split('_')[0]));
	return [...new Set([...text.matchAll(BACKTICKED)].map((m) => m[1]))].filter(
		(n) => tools.has(n) || (verbs.has(n.split('_')[0]) && !fields.has(n)),
	);
}

/** @param {string} markdown */
export function readmeWords(markdown) {
	return markdown
		.replace(/^```[\s\S]*?^```/gm, '')
		.split(/\s+/)
		.filter((w) => /[A-Za-z0-9]/.test(w)).length;
}

/**
 * @param {string} text
 * @returns {Record<string, string> | null}
 */
export function frontMatter(text) {
	const m = /^---\n([\s\S]*?)\n---\n/.exec(text);
	if (!m) return null;
	/** @type {Record<string, string>} */
	const out = {};
	for (const line of m[1].split('\n')) {
		const kv = /^([A-Za-z-]+):\s*(.*)$/.exec(line);
		if (kv) out[kv[1]] = kv[2].trim();
	}
	return out;
}

/** @param {string} dir */
function walk(dir) {
	/** @type {string[]} */
	const out = [];
	for (const entry of readdirSync(dir)) {
		const p = join(dir, entry);
		out.push(p);
		if (statSync(p).isDirectory()) out.push(...walk(p));
	}
	return out;
}

/**
 * @param {string} pluginDir
 * @param {Set<string>} tools
 * @param {Set<string>} [fields]
 * @param {Set<string>} [words]
 * @returns {string[]}
 */
export function checkPlugin(pluginDir, tools, fields = connectorFields(), words = connectorWords()) {
	/** @type {string[]} */
	const errors = [];
	const at = (/** @type {string} */ p) => relative(pluginDir, p) || '.';

	/** @type {any} */
	let manifest = null;
	try {
		manifest = JSON.parse(readFileSync(join(pluginDir, '.claude-plugin', 'plugin.json'), 'utf8'));
	} catch (e) {
		return [`.claude-plugin/plugin.json is missing or not JSON: ${/** @type {Error} */ (e).message}`];
	}
	const name = manifest.name;
	if (typeof name !== 'string' || !NAME.test(name)) {
		errors.push(`plugin.json "name" must be lowercase letters, digits and hyphens, up to 64 characters: ${JSON.stringify(name)}`);
	} else if (RESERVED.has(name)) {
		errors.push(`plugin.json "name" is a word the directory reserves: ${name}`);
	}
	if (typeof manifest.version !== 'string' || !SEMVER.test(manifest.version)) {
		errors.push(`plugin.json "version" must be a semantic version: ${JSON.stringify(manifest.version)}`);
	}
	if (typeof manifest.description !== 'string' || manifest.description.trim() === '') {
		errors.push('plugin.json "description" is missing');
	}
	if (typeof manifest.author?.name !== 'string' || manifest.author.name.trim() === '') {
		errors.push('plugin.json "author.name" is missing');
	}
	if (typeof manifest.license !== 'string' && !existsSync(join(pluginDir, 'LICENSE'))) {
		errors.push('no license: set "license" in plugin.json or add a LICENSE file');
	}
	if (typeof manifest.privacyPolicyUrl !== 'string' || !manifest.privacyPolicyUrl.startsWith('https://')) {
		errors.push('plugin.json "privacyPolicyUrl" must be an https URL, because the plugin reaches a connector');
	}

	const readme = join(pluginDir, 'README.md');
	if (!existsSync(readme)) {
		errors.push('README.md is missing');
	} else if (readmeWords(readFileSync(readme, 'utf8')) < 40) {
		errors.push('README.md has fewer than 40 words outside code blocks');
	}

	const mcpPath = join(pluginDir, '.mcp.json');
	if (existsSync(mcpPath)) {
		/** @type {any} */
		let mcp = null;
		try {
			mcp = JSON.parse(readFileSync(mcpPath, 'utf8'));
		} catch (e) {
			errors.push(`.mcp.json is not JSON: ${/** @type {Error} */ (e).message}`);
		}
		for (const [key, server] of Object.entries(mcp?.mcpServers ?? {})) {
			const s = /** @type {any} */ (server);
			if (s?.type !== 'http') errors.push(`.mcp.json server "${key}" must be type "http"`);
			if (typeof s?.url !== 'string' || !/^https:\/\/[^/]+\/functions\/v1\/mcp$/.test(s.url)) {
				errors.push(`.mcp.json server "${key}" url must be https://<host>/functions/v1/mcp, the mcp Edge Function: ${JSON.stringify(s?.url)}`);
			}
			if (s?.headers) errors.push(`.mcp.json server "${key}" carries headers; the connector signs in through OAuth, never a key`);
		}
	}

	if (existsSync(join(pluginDir, 'bin'))) errors.push('a top-level bin/ stops claude.ai and Cowork installing the plugin');

	for (const p of walk(pluginDir)) {
		const base = p.split(/[\\/]/).pop() ?? '';
		if (SYSTEM_FILES.has(base)) errors.push(`${at(p)}: system file the directory blocks`);
		if (/\.(md|json)$/.test(p) && PICTOGRAPH.test(readFileSync(p, 'utf8'))) errors.push(`${at(p)}: carries an emoji`);
	}

	const skillsDir = join(pluginDir, 'skills');
	const skills = existsSync(skillsDir) ? readdirSync(skillsDir).filter((d) => statSync(join(skillsDir, d)).isDirectory()) : [];
	if (skills.length === 0) errors.push('no skills/<name>/SKILL.md');
	for (const skill of skills) {
		const file = join(skillsDir, skill, 'SKILL.md');
		if (!existsSync(file)) {
			errors.push(`skills/${skill}: no SKILL.md`);
			continue;
		}
		const text = readFileSync(file, 'utf8');
		const fm = frontMatter(text);
		if (!fm) {
			errors.push(`skills/${skill}/SKILL.md: no front matter`);
			continue;
		}
		if (fm.name !== skill) errors.push(`skills/${skill}/SKILL.md: front matter name ${JSON.stringify(fm.name)} is not its folder name`);
		if (!fm.description) errors.push(`skills/${skill}/SKILL.md: front matter has no description`);
		const named = toolRefs(text, tools, fields);
		if (named.length === 0) errors.push(`skills/${skill}/SKILL.md: names no connector tool`);
		for (const tool of named) {
			if (!tools.has(tool)) {
				errors.push(`skills/${skill}/SKILL.md: names \`${tool}\`, which the connector does not register`);
			}
		}
		for (const word of unknownNames(text, words)) {
			if (named.includes(word)) continue;
			errors.push(`skills/${skill}/SKILL.md: names \`${word}\`, a field or value the connector's sources never use`);
		}
	}
	return errors;
}

/** @param {string} [root] */
export function pluginDirs(root = PLUGINS_DIR) {
	if (!existsSync(root)) return [];
	return readdirSync(root)
		.map((d) => join(root, d))
		.filter((d) => existsSync(join(d, '.claude-plugin', 'plugin.json')));
}

function main() {
	const tools = connectorTools();
	if (tools.size === 0) {
		console.error(`::error::found no registerTool('…') call in ${relative(REPO_ROOT, MCP_DIR)}; the guard's pattern no longer matches the connector`);
		process.exit(1);
	}
	const dirs = pluginDirs();
	if (dirs.length === 0) {
		console.error(`::error::no plugin under ${relative(REPO_ROOT, PLUGINS_DIR)}; the guard would pass having checked nothing`);
		process.exit(1);
	}
	let failed = false;
	for (const dir of dirs) {
		const errors = checkPlugin(dir, tools);
		for (const e of errors) console.error(`::error file=${relative(REPO_ROOT, dir)}::${e}`);
		if (errors.length > 0) failed = true;
		else console.log(`${relative(REPO_ROOT, dir)}: ok`);
	}
	if (failed) process.exit(1);
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) main();
