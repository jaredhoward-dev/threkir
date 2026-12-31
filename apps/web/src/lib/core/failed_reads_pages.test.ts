import { test } from 'node:test';
import assert from 'node:assert/strict';
import { globSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { stripComments } from './strip_comments.ts';

// The other half of failed_reads.test.ts, which reads core/data.ts: pages and
// components ask Supabase directly too, and supabase-js answers a failed read
// with `{ data: null, error }` rather than a throw, so an error nobody reads is
// drawn as "there is nothing" (decisions § 3534, § 3646).

const SRC = resolve(import.meta.dirname, '../..');
const FILES = globSync('{routes,lib/components}/**/*.{svelte,ts}', { cwd: SRC })
	.filter((f) => !f.endsWith('.test.ts'))
	.sort();

/// Why a failure misleads nobody. Keyed by file, function and the variable
/// holding the read.
const HARMLESS: Record<string, string> = {
	'lib/components/CoachChat.svelte loadContextSummary: count': 'the plan is named without its number of weeks',
	'lib/components/CoachChat.svelte runTurn: refreshed': 'the turn is sent again on the old token, is refused, and says to sign in',
	'routes/clubs/join/[token]/+page.svelte redeem: data': 'the join went through; the page opens the club list instead of the club',
	'routes/live/[id]/+page.svelte ensureRunIsVisible: profile': 'the runner is shown by handle, as to a stranger',
	'routes/live/[id]/+page.svelte ensureRunIsVisible: vfr': 'the name stays hidden, as to a stranger',
	'routes/live/[id]/+page.svelte ensureRunIsVisible: rfv': 'the name stays hidden, as to a stranger',
};

/// Real faults not fixed yet, each with the day it was listed. The settings
/// pages wait for PR #1761, which is changing them.
const OWED: Record<string, string> = {
	'routes/settings/+layout.svelte top: data': '2026-12-31: asks for a weight and a default privacy the runner may have set',
	'routes/settings/account/data/+page.svelte countRuns: count': '2026-12-31: the export card leaves out how many runs it will hold',
	'routes/settings/devices/+page.svelte top: data': '2026-12-31: an empty list of devices',
	'routes/settings/devices/+page.svelte refreshCurrentDeviceRow: data': '2026-12-31: this device keeps showing its old row',
};

const ASKS = /\bsupabase\w*\b|\.rpc\(|\.from\((?:TABLES|['"])/;
const DECLARED = /\b(?:const|let)\s+(\{[^{}=]*\}|\[[^\]=]*\]|\w+)(?:\s*:\s*[^=\n]+)?\s*=\s*(?=[^=>])/g;
/// The same without a keyword: `rows = await supabase…`.
const ASSIGNED = /(?:^|[;{}(\n])\s*(\{[^{}=]*\}|\w+)\s*=\s*(?=await\b)/g;
const NOT_A_READ = /^(?:async )?(?:\([^)]*\)|\w+)\s*(?::[^=]+)?=>|^(?:createClient|\(?await import)/;

/// From [start] to the end of the statement that begins there.
function statementEnd(code: string, start: number): number {
	let depth = 0;
	for (let i = start; i < code.length; i++) {
		if ('([{'.includes(code[i])) depth++;
		else if (')]}'.includes(code[i])) {
			if (depth-- === 0) return i;
		} else if (code[i] === ';' && depth === 0) return i;
	}
	return code.length;
}

/// [code] with only what can read a variable left in it: not a string, a key,
/// another value's property, a name being declared, or a line to the console.
function uses(code: string): string {
	let out = code.replace(/'(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*"/g, "''");
	const LOG = /\bconsole\.\w+\(/;
	for (let at = out.search(LOG); at >= 0; at = out.search(LOG)) {
		out = out.slice(0, at) + out.slice(statementEnd(out, out.indexOf('(', at) + 1) + 1);
	}
	return out
		.replace(/\b(?:const|let)\s*\{[^{}=]*\}\s*=/g, '')
		.replace(/\bcatch\s*\(\w+\)/g, 'catch')
		.replace(/([{,]\s*)\w+\s*:(?!:)/g, '$1');
}

/// Every Supabase answer in [code] whose `data` or `count` is taken and whose
/// `error` is never read, as `function: variable`. Two of one name in one
/// function are two hits, so a listed read cannot hide another.
function errorsNotRead(code: string): string[] {
	const found: string[] = [];
	for (const part of code.split(/\n(?=\t?(?:export )?(?:async )?function )/)) {
		const name = /^\t?(?:export )?(?:async )?function (\w+)/.exec(part)?.[1] ?? 'top';
		const fields = (names: string, rest: string) => {
			const taken = /\b(?:data|count)\b(?:\s*:\s*(\w+))?/.exec(names);
			if (!taken) return;
			const error = /\berror\b(?:\s*:\s*(\w+))?/.exec(names);
			if (error && new RegExp(`(?<![.\\w])${error[1] ?? 'error'}\\b`).test(uses(rest))) return;
			found.push(`${name}: ${taken[1] ?? taken[0]}`);
		};
		for (const m of [...part.matchAll(DECLARED), ...part.matchAll(ASSIGNED)]) {
			const start = m.index + m[0].length;
			const end = statementEnd(part, start);
			const asked = part.slice(start, end);
			if (!ASKS.test(asked) || NOT_A_READ.test(asked)) continue;
			const rest = part.slice(end);
			if (m[1].startsWith('{')) {
				fields(m[1], rest);
				continue;
			}
			for (const [held] of m[1].matchAll(/\w+/g)) {
				if (!new RegExp(`\\b${held}\\??\\.(?:data|count)\\b`).test(rest)) continue;
				if (!new RegExp(`\\b${held}\\??\\.error\\b`).test(uses(rest))) found.push(`${name}: ${held}`);
			}
		}
		// `(await supabase…).data`, wherever it is written.
		for (const m of part.matchAll(/\(\s*await\b/g)) {
			const end = statementEnd(part, m.index + 1);
			if (!ASKS.test(part.slice(m.index, end)) || !/^\)\s*\??\.(?:data|count)\b/.test(part.slice(end))) continue;
			const held = /(\w+)(?:\s*:[^=\n]+)?\s*=\s*$/.exec(part.slice(0, m.index))?.[1];
			found.push(`${name}: ${held ?? 'inline'}`);
		}
		for (const m of part.matchAll(/\.then\(\s*(?:async )?\(\{([^{}]*)\}\)\s*=>/g)) {
			fields(m[1], part.slice(m.index + m[0].length));
		}
	}
	return found;
}

test('the page scan sees each way of dropping an error, and none that reads it', () => {
	const drops = (line: string) => errorsNotRead(`\n\tasync function f() {\n${line}\n\t}`);
	assert.deepEqual(drops("const { data } = await supabase.from('a').select();"), ['f: data']);
	assert.deepEqual(drops("const { data: rows } = await supabase\n.from('a')\n.select();"), ['f: rows']);
	assert.deepEqual(drops("const { count } = await supabase.from(TABLES.runs).select();"), ['f: count']);
	assert.deepEqual(drops("const { data, error } = await supabase.from('a').select(); use(data);"), ['f: data']);
	assert.deepEqual(drops("const res = await supabase.rpc('a'); use(res.data ?? []);"), ['f: res']);
	assert.deepEqual(drops("const rows = (await supabase.rpc('a')).data;"), ['f: rows']);
	assert.deepEqual(drops("rows = (await supabase.rpc('a')).data;"), ['f: rows']);
	assert.deepEqual(drops("use((await supabase.from('a').select('id', { count: 'exact' })).count);"), ['f: inline']);
	assert.deepEqual(drops("let res; res = await supabase.rpc('a'); use(res.data);"), ['f: res']);
	const read = "const { data, error } = await supabase.rpc('a'); ";
	assert.deepEqual(drops(read + "use(data); console.error('no rows');"), ['f: data']);
	assert.deepEqual(drops(read + "console.warn('failed', error?.message); use(data);"), ['f: data']);
	assert.deepEqual(drops(read + "showToast(m('a.error'), 'error');"), ['f: data']);
	assert.deepEqual(drops(read + 'use(data, { error: null }, other.error);'), ['f: data']);
	assert.deepEqual(drops(read + 'try { use(data); } catch (error) { stop(); }'), ['f: data']);
	assert.deepEqual(drops("const res = await supabase.rpc('a'); console.warn(res.error); use(res.data);"), ['f: res']);
	assert.deepEqual(drops(read + 'if (error) console.warn(error); else use(data);'), []);
	assert.deepEqual(drops(read + 'return { data, failed: error !== null };'), []);
	assert.deepEqual(
		drops("const [a, b] = await Promise.all([supabase.rpc('a'), supabase.rpc('b')]); if (a.error) stop(); use(a.data, b.data);"),
		['f: b'],
	);
	assert.deepEqual(drops("supabase.from('a').select().then(({ data }) => use(data));"), ['f: data']);
	assert.deepEqual(drops("const { data, error } = await supabase.rpc('a'); if (error) throw error;"), []);
	assert.deepEqual(drops("const { data, error: err } = await supabase.rpc('a'); if (err) throw err;"), []);
	assert.deepEqual(drops("const res = await supabase.rpc('a'); if (res.error) throw res.error; use(res.data);"), []);
	assert.deepEqual(drops("const { error } = await supabase.from('a').insert({}); if (error) throw error;"), []);
	assert.deepEqual(drops("const { data } = await fetchThings();"), []);
	assert.deepEqual(
		drops("if (a) { const { count } = await supabase.rpc('a'); }\nconst { count } = await supabase.rpc('b');"),
		['f: count', 'f: count'],
	);
});

test('a page or component read that drops its error is listed with what that costs', () => {
	const found = FILES.flatMap((f) =>
		errorsNotRead(stripComments(readFileSync(resolve(SRC, f), 'utf-8'))).map((hit) => `${f} ${hit}`),
	);
	assert.deepEqual(
		found.sort(),
		[...Object.keys(HARMLESS), ...Object.keys(OWED)].sort(),
		'read the error and say so on the page, or list the read here with why a failure misleads nobody',
	);
});
