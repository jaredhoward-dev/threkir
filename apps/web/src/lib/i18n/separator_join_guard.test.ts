import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { stripComments, stripSvelteComments } from '../core/strip_comments';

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

// A list joined with a literal ", " (or " and ", " or ", "、") is the same
// slip for a list: Japanese runs a list with "、", German puts "und" before
// the last item. It goes through `formatList` (web `i18n/list_format.ts`,
// mobile `l10n/list_format.dart`), decisions § 2717. A join can't tell a
// localised list from a CSS value or an HTTP header, so every literal list
// join is an offender unless LIST_JOIN_EXEMPT names its file, with the count
// and why the text never reaches a reader in their language.
const LIST_JOIN = /\.join\(['"](?:, |、| and | or | & )['"]\)/;

const WEB_RULES: [string, RegExp][] = [
	// `${m('x')}: ${y}` / `${t('x', {…})}, ${y}` in a template literal
	['template literal', /\$\{(?:m|t)\((?:[^`]|`[^`]*`)*?\)\}[:.,] \$\{/],
	// {m('x')}: {y} or {m('x')}: <strong> in Svelte markup
	['markup', /\{(?:m|t)\('[^']+'(?:, \{[^{}]*\})?\)\}[:.,] [{<]/],
	// {#if note}: {note}
	['markup after #if', /\{#if [^}]+\}[:.] \{/],
	// [a, b].join('. ') / .join(': ')
	['join', /\.join\(['"][.:] ['"]\)/],
	['list join', LIST_JOIN],
];

const DART_RULES: [string, RegExp][] = [
	// '${l10n.x}: $y', '${l10n.x(a)}. ${y}', '${ml.x}, $y'
	['interpolation', /\$\{(?:l10n|ml|_l10n|loc)\.[^}]*\}[:.,] \$/],
	['join', /\.join\(['"][.:] ['"]\)/],
	['list join', LIST_JOIN],
];

/// Files whose literal list joins never reach a reader as localised text,
/// counted so a new join in the same file still fails.
const LIST_JOIN_EXEMPT: Record<string, [number, string]> = {
	'lib/billing/donate_link.ts': [1, 'the operator config check, English by design'],
	'lib/components/RunMap.svelte': [1, 'a CSS gradient'],
	'lib/core/method_gate.ts': [1, 'the HTTP Allow header'],
	'lib/help/illustration.ts': [2, "the guide illustration validator's developer messages"],
	'lib/i18n/vite_plugin.ts': [1, 'generated code'],
	'lib/parks/course_place_search.ts': [1, "rejoins the first two parts of the geocoder's own place name"],
	'lib/integrations/strava_clubs.ts': [1, 'an address as Strava gives it, not a list'],
	'lib/share/site_meta.ts': [1, "schema.org operatingSystem, a machine-read comma list, not prose"],
	'lib/routes/route_request/handler.ts': [1, "the model's instructions, which no reader sees"],
	'lib/routes/route_gpx.ts': [1, 'GPX file text, the same on both platforms'],
	'lib/training/plan_edit/ops.ts': [1, "the Coach model's English prompt"],
	'csv_run_importer.dart': [1, 'an English import diagnostic naming the stored activity-type codes'],
	'route_gpx.dart': [1, 'GPX file text, the same on both platforms'],
	'strava_importer.dart': [1, "the refusal's English diagnostic; the screen translates its kind"],
};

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

function offenders(text: string, rules: [string, RegExp][], svelte = false): string[] {
	const found: string[] = [];
	const code = svelte ? stripSvelteComments(text) : stripComments(text);
	code.split('\n').forEach((line, i) => {
		for (const [name, re] of rules) if (re.test(line)) found.push(`${i + 1} (${name}): ${line.trim()}`);
	});
	return found;
}

/// Offenders per file, after the exempt list joins are taken out. Records how
/// many list joins each exempt file still has, so a stale count fails.
function scan(root: string, files: string[], rules: [string, RegExp][], seen: Map<string, number>): string[] {
	return files.flatMap((f) => {
		const rel = relative(root, f);
		const found = offenders(readFileSync(f, 'utf8'), rules, f.endsWith('.svelte'));
		const lists = found.filter((o) => o.includes('(list join)'));
		if (LIST_JOIN_EXEMPT[rel]) {
			seen.set(rel, lists.length);
			return found.filter((o) => !o.includes('(list join)')).map((o) => `${rel}:${o}`);
		}
		return found.map((o) => `${rel}:${o}`);
	});
}

const seen = new Map<string, number>();

test('web: no catalogue lookup glued to the next piece with a literal separator, no list joined by hand', () => {
	const files = walk(WEB_SRC, /\.(ts|svelte)$/, /\/i18n\/locales\/|\.test\.ts$|\/help\/translations\//);
	assert.deepEqual(scan(WEB_SRC, files, WEB_RULES, seen), []);
});

test('mobile: no catalogue lookup glued to the next piece with a literal separator, no list joined by hand', () => {
	const files = walk(MOBILE_LIB, /\.dart$/, /\/l10n\/gen\//);
	assert.deepEqual(scan(MOBILE_LIB, files, DART_RULES, seen), []);
});

test('every list-join exemption still matches its file', () => {
	for (const [file, [count, why]] of Object.entries(LIST_JOIN_EXEMPT)) {
		assert.equal(seen.get(file), count, `${file} (${why}) is exempt for ${count} list join(s); update the count or drop the entry`);
	}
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

test('the guard catches a list joined by hand', () => {
	const web = (s: string) => offenders(s, WEB_RULES).length;
	assert.equal(web("plans: blockers.map((p) => p.name).join(', '),"), 1);
	assert.equal(web("{ fields: unsetFields.join(', ') }"), 1);
	assert.equal(web("names.join(' and ')"), 1);
	assert.equal(web("label: `${m('runs.today')}, ${day}`,"), 1);
	assert.equal(web("plans: formatList(blockers.map((p) => p.name)),"), 0);
	assert.equal(web("q.set('stats', stats.join(','));"), 0);

	const dart = (s: string) => offenders(s, DART_RULES).length;
	assert.equal(dart("              blockers.map((p) => p.name).join(', '),"), 1);
	assert.equal(dart("    ].join(', ');"), 1);
	assert.equal(dart("        label: isToday ? '${ml.currentDateLabel}, $dayLabel' : dayLabel,"), 1);
	assert.equal(dart("              formatList(l10n, [for (final p in blockers) p.name]),"), 0);
	assert.equal(dart("    parts.add('BYDAY=${ordered.join(',')}');"), 0);
});
