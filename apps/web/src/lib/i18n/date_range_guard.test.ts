import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { stripComments, stripSvelteComments } from '../core/strip_comments';

// Two formatted dates joined in code with " – " or " → " impose the English
// separator and repeat what the pair shares; "{month} {year}" glued in code
// imposes English order (ja writes 2026年11月). A span of days goes through
// `formatDateRange` (web: Intl.DateTimeFormat.formatRange; mobile:
// l10n/date_format.dart with the catalogue's `commonDateRange`), a month with
// its year through `monthYearLabel` / `formatMonthYear`, decisions § 2718.
// The guard knows a date formatter by its name (`formatDateShort`, `fmtDay`,
// `shortDate`, `toLocaleDateString`, …), so it catches the shape where the code
// names the formatter on both sides; a join of two plain variables is review's.

const HERE = dirname(fileURLToPath(import.meta.url));
const WEB_SRC = resolve(HERE, '../..');
const MOBILE_LIB = resolve(HERE, '../../../../mobile_android/lib');

// A call whose name says it renders a date or a day, with one level of
// nested parentheses or braces in its arguments.
const DATE_CALL = String.raw`(?:\w*(?:Date|Day)\w*|toLocaleDateString)\((?:[^()]|\([^()]*\))*\)`;
// The second end: optional receiver, then a date-named call. Dart may close
// one string literal and open the next on the following line.
const NEXT_DATE = String.raw`\s*(?:['"]\s*['"])?\s*\$?\{?\s*(?:[\w.]+\.)?(?:\w*(?:Date|Day)\w*|toLocaleDateString)\(`;
const SEP = '[–—→〜～]';

const RULES: [string, RegExp][] = [
	['date range', new RegExp(`${DATE_CALL}\\s*\\}?\\s*${SEP}${NEXT_DATE}`)],
	[
		'month + year',
		/(?:monthName|formatMonthName)\((?:[^()]|\([^()]*\))*\)\s*\}?\s*['"]?\s*(?:['"]\s*)?\$?\{?\s*[\w.]*\.(?:year|getFullYear\(\))\b/,
	],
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

/// Comments are blanked by the shared stripper (newlines kept, so line
/// numbers still match), then each rule runs over the whole text, so a join
/// split across lines is still one match.
export function offenders(text: string, svelte = false): string[] {
	const code = svelte ? stripSvelteComments(text) : stripComments(text);
	const found: string[] = [];
	for (const [name, re] of RULES) {
		const g = new RegExp(re.source, 'g');
		for (const m of code.matchAll(g)) {
			const line = code.slice(0, m.index).split('\n').length;
			found.push(`${line} (${name}): ${m[0].replace(/\s+/g, ' ').slice(0, 120)}`);
		}
	}
	return found;
}

function scan(root: string, files: string[]): string[] {
	return files.flatMap((f) => offenders(readFileSync(f, 'utf8'), f.endsWith('.svelte')).map((o) => `${relative(root, f)}:${o}`));
}

test('web: no date range or month-year assembled in code', () => {
	const files = walk(WEB_SRC, /\.(ts|svelte)$/, /\/i18n\/locales\/|\.test\.ts$|\/help\/translations\//);
	assert.deepEqual(scan(WEB_SRC, files), []);
});

test('mobile: no date range or month-year assembled in code', () => {
	const files = walk(MOBILE_LIB, /\.dart$/, /\/l10n\/gen\//);
	assert.deepEqual(scan(MOBILE_LIB, files), []);
});

test('the guard catches the slips it exists for', () => {
	const n = (s: string) => offenders(s).length;
	// The shapes this guard replaced (decisions § 2718).
	assert.equal(
		n(
			"return `${d.toLocaleDateString(fmtLocale, { month: 'short', day: 'numeric' })} – ${end.toLocaleDateString(\n\tfmtLocale,\n\t{ month: 'short', day: 'numeric', year: 'numeric' },\n)}`;",
		),
		1,
	);
	assert.equal(n('{formatDateShort(p.start_date)} → {formatDateShort(p.end_date)}'), 1);
	assert.equal(n("      return '${shortDate(start, localeTag)} – ${shortDate(end, localeTag)}';"), 1);
	assert.equal(n("      '${formatDateShort(p.startDate, tag)} → '\n      '${formatDateMed(p.endDate, tag)} · '"), 1);
	assert.equal(n("      return '${monthName(anchor.month, localeTag)} ${anchor.year}';"), 1);
	assert.equal(n('<h3>{monthName(current.month, currentLocale())} {current.year}</h3>'), 1);
	assert.equal(n("'${formatMonthName(month, tag)} '\n'${month.year}',"), 1);
	// What it must leave alone.
	assert.equal(n('{formatDateRange(p.start_date, p.end_date, DATE_RANGE_SHORT)}'), 0);
	assert.equal(n("{fmtDist(Number(seg.start_distance_m))}–{fmtDist(Number(seg.end_distance_m))}"), 0);
	assert.equal(n('`${step.targetRepsMin}–${step.targetRepsMax}`'), 0);
	assert.equal(n("    final dates = formatDateRange(plan.startDate, plan.endDate, tag, withYear: false);"), 0);
	assert.equal(n("  // '${formatDateShort(a, tag)} → ${formatDateShort(b, tag)}'"), 0);
});
