import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

// A catalogue lookup glued to the next piece with a literal ": " or ". "
// ("Closed: …", "Verified. Recorded live…") reads wrong outside English:
// Japanese takes "：" and "。" with no space, French a space before the colon.
// The join is the catalogue's (`common.labelValue` / `common.sentencePair`,
// mobile `commonLabelValue` / `commonSentencePair`), decisions § 2714. This
// guard catches the shape where the code itself names the lookup; a join of
// two plain variables can't be told from code that isn't text, so review
// still owns those.

const HERE = dirname(fileURLToPath(import.meta.url));
const WEB_SRC = resolve(HERE, '../..');
const MOBILE_LIB = resolve(HERE, '../../../../mobile_android/lib');

const WEB_RULES: [string, RegExp][] = [
	// `${m('x')}: ${y}` / `${t('x', {…})}. ${y}` in a template literal
	['template literal', /\$\{(?:m|t)\((?:[^`]|`[^`]*`)*?\)\}[:.] \$\{/],
	// {m('x')}: {y} or {m('x')}: <strong> in Svelte markup
	['markup', /\{(?:m|t)\('[^']+'(?:, \{[^{}]*\})?\)\}[:.] [{<]/],
	// {#if note}: {note}
	['markup after #if', /\{#if [^}]+\}[:.] \{/],
	// [a, b].join('. ') / .join(': ')
	['join', /\.join\(['"][.:] ['"]\)/],
];

const DART_RULES: [string, RegExp][] = [
	// '${l10n.x}: $y', '${l10n.x(a)}. ${y}', '${ml.x}: …'
	['interpolation', /\$\{(?:l10n|ml|_l10n|loc)\.[^}]*\}[:.] \$/],
	['join', /\.join\(['"][.:] ['"]\)/],
];

function walk(dir: string, ext: RegExp, skip: RegExp): string[] {
	const out: string[] = [];
	for (const name of readdirSync(dir)) {
		const path = join(dir, name);
		if (skip.test(path)) continue;
		if (statSync(path).isDirectory()) out.push(...walk(path, ext, skip));
		else if (ext.test(name)) out.push(path);
	}
	return out;
}

function offenders(text: string, rules: [string, RegExp][]): string[] {
	const found: string[] = [];
	text.split('\n').forEach((line, i) => {
		if (/^\s*(\/\/|\*|\/\*)/.test(line)) return;
		for (const [name, re] of rules) if (re.test(line)) found.push(`${i + 1} (${name}): ${line.trim()}`);
	});
	return found;
}

function scan(root: string, files: string[], rules: [string, RegExp][]): string[] {
	return files.flatMap((f) => offenders(readFileSync(f, 'utf8'), rules).map((o) => `${relative(root, f)}:${o}`));
}

test('web: no catalogue lookup glued to the next piece with a literal ": " or ". "', () => {
	const files = walk(WEB_SRC, /\.(ts|svelte)$/, /\/i18n\/locales\/|\.test\.ts$|\/help\/translations\//);
	assert.deepEqual(scan(WEB_SRC, files, WEB_RULES), []);
});

test('mobile: no catalogue lookup glued to the next piece with a literal ": " or ". "', () => {
	const files = walk(MOBILE_LIB, /\.dart$/, /\/l10n\/gen\//);
	assert.deepEqual(scan(MOBILE_LIB, files, DART_RULES), []);
});

test('the guard catches the slips it exists for', () => {
	const web = (s: string) => offenders(s, WEB_RULES).length;
	assert.equal(web("label: `${m('discover.nearLabel')}: ${nearLabel}`,"), 1);
	assert.equal(web("{m(statusKey)}{#if course.status_note}: {course.status_note}{/if}"), 1);
	assert.equal(web("<span>{m('privacyZonePicker.radiusLabel')}: <strong>{r}</strong></span>"), 1);
	assert.equal(web("{t('gym.detail.lastTime', { date: d })}: {prevSetLine(lt.prev)}"), 1);
	assert.equal(web("[a, b].join('. ')"), 1);
	assert.equal(web("label: m('common.labelValue', { label: m('discover.nearLabel'), value: nearLabel }),"), 0);
	assert.equal(web("parts.join(' · ')"), 0);
	assert.equal(web("return `${code}: ${collapsed}`;"), 0);

	const dart = (s: string) => offenders(s, DART_RULES).length;
	assert.equal(dart("    final label = '${l10n.parkCourseVerifiedBadge}. ${l10n.parkCourseVerifiedHint}';"), 1);
	assert.equal(dart("                '${l10n.gymDetailLastTime(dateText)}: $prevSet',"), 1);
	assert.equal(dart("    final label = l10n.commonSentencePair(a, b);"), 0);
	assert.equal(dart("      '$debugLabel: $op before init()'"), 0);
});
