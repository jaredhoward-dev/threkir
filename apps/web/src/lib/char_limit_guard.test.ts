import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { join, relative, resolve } from 'node:path';
import { parse } from 'svelte/compiler';
import { DM_BODY_MAX } from './social/dm_edit.ts';

// The server counts a capped text column in code points. `maxlength` and
// `.length` count UTF-16 units, so a field held to either refuses text the
// server takes, and `maxlength` also cuts a paste with nothing said (decisions
// § 3492). A capped field takes `charLimit`, and a check in script takes
// `withinChars` or `clampChars`. The phone's twin of this guard is
// apps/mobile_android/test/char_limit_guard_test.dart.

const SRC = resolve(new URL('..', import.meta.url).pathname);

/// Fields that hold digits or a code, where the units cannot differ. An entry
/// that no longer matches fails, so the list only shrinks.
const ALLOW_MAXLENGTH: Record<string, { count: number; why: string }> = {
	'lib/components/EventEditor.svelte': { count: 1, why: 'a three-letter currency code' },
	'lib/components/RunEditor.svelte': { count: 3, why: 'hour, minute and second digits' },
};

const ALLOW_LENGTH: Record<string, { count: number; why: string }> = {
	'lib/oauth/client_name.ts': { count: 2, why: '`chars` is already an array of code points' },
	'lib/util/loggable_message.ts': { count: 2, why: 'a log line, not a field' },
	'lib/integrations/import_failures.ts': { count: 2, why: 'an error detail, not a field' },
};

const CAP = String.raw`(?:lengthLimit\(|TEXT_LIMITS\.|(?:[A-Z]+_)*(?:NAME|TITLE|PLACE|NOTES?|TEXT|MESSAGE|REASON|EMAIL|REQUEST|DESCRIPTION|LABEL|SURFACE)_MAX\b|MAX_[A-Z_]*CHARS\b|(?:[A-Z]+_)+MAX_CHARS\b)`;
const LENGTH = new RegExp(
	String.raw`\.length\s*(?:>=?|<=?)\s*${CAP}|\.slice\(0,\s*${CAP}`,
	'g',
);

/// Every element or component attribute named `maxlength`, read from the
/// parsed markup so a comment or a string that says the word is not one.
function maxlengthHits(source: string): number {
	let n = 0;
	const visit = (node: unknown): void => {
		if (Array.isArray(node)) return node.forEach(visit);
		if (!node || typeof node !== 'object') return;
		const attr = node as { type?: string; name?: string };
		if (attr.type === 'Attribute' && attr.name?.toLowerCase() === 'maxlength') n++;
		for (const [key, value] of Object.entries(node)) if (key !== 'metadata') visit(value);
	};
	visit(parse(source, { modern: true }).fragment);
	return n;
}

/// Reads line by line and skips only whole-line comments, so what it cannot
/// tell from code is reported rather than passed over.
function lengthHits(source: string): number {
	return source
		.split('\n')
		.filter((line) => !/^\s*(?:\/\/|\/?\*)/.test(line) && !/Array\.from\(|\[\.\.\./.test(line))
		.reduce((n, line) => n + (line.match(LENGTH) ?? []).length, 0);
}

/// The limit in each `[text, limit]` pair of every `refuseTooLong(...)` call.
function refusedLimits(source: string): string[] {
	const out: string[] = [];
	for (const call of source.matchAll(/refuseTooLong\(/g)) {
		const start = call.index + call[0].length;
		let depth = 1;
		let end = start;
		for (; end < source.length && depth > 0; end++) {
			if (source[end] === '(') depth++;
			else if (source[end] === ')') depth--;
		}
		for (const pair of source.slice(start, end - 1).matchAll(/,\s*([^,[\]]+)\]/g)) {
			if (pair[1] !== 'number') out.push(pair[1]);
		}
	}
	return out;
}

/// Limits a save refuses by that the file's own fields are not held to.
function splitLimits(source: string): string[] {
	return refusedLimits(source).filter((limit) => /^\d/.test(limit) || !source.includes(`charLimit(${limit},`));
}

function walk(dir: string, out: string[] = []): string[] {
	for (const entry of readdirSync(dir, { withFileTypes: true })) {
		const path = join(dir, entry.name);
		if (entry.isDirectory()) walk(path, out);
		else if (/\.(svelte|ts)$/.test(entry.name) && !entry.name.endsWith('.test.ts')) out.push(path);
	}
	return out;
}

const files = walk(SRC).map((path) => ({ rel: relative(SRC, path), source: readFileSync(path, 'utf8') }));

test('the scan finds the shapes it is for', () => {
	assert.equal(maxlengthHits('<input maxlength="120" />'), 1);
	assert.equal(maxlengthHits('<input {maxlength} />'), 1);
	assert.equal(maxlengthHits('{#if a}<Field maxlength={9} />{/if}'), 1);
	assert.equal(maxlengthHits('<!-- No maxlength here. -->'), 0);
	assert.equal(lengthHits('if (title.length > GROUP_RUN_TITLE_MAX) return;'), 1);
	assert.equal(lengthHits("if (name.length > lengthLimit('routes.name')) return;"), 1);
	assert.equal(lengthHits('const t = request.trim().slice(0, MAX_PLAN_REQUEST_CHARS);'), 1);
	assert.equal(lengthHits('const n = [...text].length <= FLAG_NOTE_MAX;'), 0);
	assert.equal(lengthHits('if (rows.length > MAX_ROWS) return;'), 0);
	assert.deepEqual(refusedLimits("if (refuseTooLong([a, 500], [b ? c : null, lengthLimit('x.y')])) return;"), ['500', "lengthLimit('x.y')"]);
	assert.deepEqual(refusedLimits('refuseTooLong(...rows.map((r): [string, number] => [r.name, NAME_MAX]))'), ['NAME_MAX']);
	assert.deepEqual(splitLimits('refuseTooLong([a, 500]); charLimit(500, () => a)'), ['500']);
	assert.deepEqual(splitLimits('refuseTooLong([a, NOTE_MAX]); charLimit(500, () => a)'), ['NOTE_MAX']);
	assert.deepEqual(splitLimits('refuseTooLong([a, NOTE_MAX]); charLimit(NOTE_MAX, () => a)'), []);
	assert.ok(files.length > 500, 'the walk found too few files — re-anchor');
});

test('no field takes a plain maxlength', () => {
	const found: Record<string, number> = {};
	for (const f of files) {
		if (!f.rel.endsWith('.svelte')) continue;
		const n = maxlengthHits(f.source);
		if (n > 0) found[f.rel] = n;
	}
	assert.deepEqual(
		found,
		Object.fromEntries(Object.entries(ALLOW_MAXLENGTH).map(([file, a]) => [file, a.count])),
		'hold a text field to its limit with {@attach charLimit(max, () => value)} from util/char_limit.svelte.ts',
	);
});

test('no text cap is checked in UTF-16 units', () => {
	const found: Record<string, number> = {};
	for (const f of files) {
		const n = lengthHits(f.source);
		if (n > 0) found[f.rel] = n;
	}
	assert.deepEqual(
		found,
		Object.fromEntries(Object.entries(ALLOW_LENGTH).map(([file, a]) => [file, a.count])),
		'compare with withinChars or clampChars from util/char_limit.ts',
	);
});

test('a save refuses by the same named limit its field shows', () => {
	const calls = files.filter((f) => f.rel.endsWith('.svelte') && refusedLimits(f.source).length > 0);
	assert.ok(calls.length > 15, 'the scan found too few saves — re-anchor');
	assert.deepEqual(
		calls.flatMap((f) => splitLimits(f.source).map((limit) => `${f.rel}: ${limit}`)),
		[],
		'give the limit one constant and pass it to both charLimit and refuseTooLong',
	);
});

test('a reply or an edit is held to the limit of the box it was first typed in', () => {
	const count = (rel: string, field: string) =>
		(files.find((f) => f.rel === rel)?.source ?? '').split(field).length - 1;
	const coach = 'lib/components/CoachChat.svelte';
	assert.equal(count(coach, '{@attach charLimit(COACH_MESSAGE_MAX, () => draft)}'), 1);
	assert.equal(count(coach, '{@attach charLimit(COACH_MESSAGE_MAX, () => editingDraft)}'), 1);
	const club = 'routes/clubs/[slug]/+page.svelte';
	assert.equal(count(club, "{@attach charLimit(lengthLimit('club_posts.body'), () => draftPost)}"), 1);
	assert.equal(count(club, "{@attach charLimit(lengthLimit('club_posts.body'), () => replyDrafts[post.id])}"), 1);
});

test("a message is held to its column's limit", () => {
	const dir = resolve(SRC, '../../backend/supabase/migrations');
	const checks = readdirSync(dir)
		.sort()
		.map((name) => /add constraint direct_messages_body_check[\s\S]*?length\(btrim\(body\)\) between 1 and (\d+)/.exec(readFileSync(join(dir, name), 'utf8')))
		.filter((m) => m !== null);
	assert.ok(checks.length > 0, 'direct_messages_body_check moved — re-anchor');
	assert.equal(DM_BODY_MAX, Number(checks.at(-1)?.[1]));
});
