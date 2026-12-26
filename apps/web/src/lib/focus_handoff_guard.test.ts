/// A control that removes itself hands focus on (WCAG 2.4.3, decisions
/// § 3342). A Retry beside a failure, a "Clear search" or "Clear filters"
/// inside the empty state it ends: the press unmounts the button, and
/// without `handsFocus` (util/focus_handoff.ts) focus falls to the page
/// body. This reads every `<button>` under src/ that names a retry or clear
/// message, through `m` or whatever name the file imports it under (`t`,
/// `tr`), and fails one whose handler does not go through `handsFocus`.
///
/// `UNMIGRATED` counts, per file, the buttons that predate the rule and have
/// not been looked at. It is not an exemption list: a count may only go
/// down, and a file that reaches zero must leave the map. A button that
/// keeps focus without the wrapper, because it stays on the page after its
/// press or its own handler moves focus, goes in `KEEPS_FOCUS` with the
/// reason and how many of the file's buttons the reason covers, so one added
/// later is still caught (decisions § 3359).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const SRC = resolve(dirname(fileURLToPath(import.meta.url)), '..');

function messageNames(source: string): string[] {
	return ['m', ...[...source.matchAll(/\bm as (\w+)/g)].map(([, alias]) => alias)];
}

function selfRemovingLabel(source: string): RegExp {
	return new RegExp(
		`\\b(?:${messageNames(source).join('|')})\\(\\s*'[\\w.]*\\.(?:retry|tryAgain|clear(?:Search|Filters|CourseFilters|All)?)'`,
		'i',
	);
}

export function unhandedButtons(source: string): string[] {
	const out: string[] = [];
	const label = selfRemovingLabel(source);
	for (const [button] of source.matchAll(/<button\b[\s\S]*?<\/button>/g)) {
		if (!label.test(button)) continue;
		if (!/\bonclick=/.test(button)) continue;
		if (/\bonclick=\{handsFocus\(/.test(button)) continue;
		out.push(button.replace(/\s+/g, ' ').slice(0, 140));
	}
	return out;
}

const OWN_HANDLER = 'its handler focuses the new Retry after a second failure, else the heading or tab of what loaded';

const KEEPS_FOCUS: Record<string, { count: number; why: string }> = {
	'lib/components/AppSearchField.svelte': { count: 1, why: 'its clear button puts focus back in the field itself' },
	'lib/components/DateRangePicker.svelte': {
		count: 1,
		why: 'Clear only disables itself, and clearPending moves focus to the start date',
	},
	'lib/components/SeasonPlanner.svelte': {
		count: 1,
		why: 'Retry is the Create button renamed, and stays until the new plan opens',
	},
	'routes/admin/club-verification/+page.svelte': { count: 1, why: OWN_HANDLER },
	'routes/admin/earnings/+page.svelte': { count: 1, why: OWN_HANDLER },
	'routes/admin/home-metrics/+page.svelte': { count: 2, why: OWN_HANDLER },
	'routes/admin/park-alerts/+page.svelte': { count: 1, why: OWN_HANDLER },
	'routes/admin/park-alerts/activity/+page.svelte': { count: 1, why: OWN_HANDLER },
	'routes/admin/reports/+page.svelte': { count: 1, why: OWN_HANDLER },
	'routes/admin/signal-quality/+page.svelte': { count: 2, why: OWN_HANDLER },
	'routes/routes/new/+page.svelte': {
		count: 1,
		why: 'Clear only disables itself, and focusAddPointAfter moves focus to Add point',
	},
};

const UNMIGRATED: Record<string, number> = {
	'lib/components/CourseAlerts.svelte': 1,
	'lib/components/NearYouSection.svelte': 1,
	'lib/components/RouteBuilder.svelte': 1,
	'lib/components/RouteConditions.svelte': 1,
	'lib/components/RouteMarkerEditor.svelte': 1,
	'lib/components/RoutePhotos.svelte': 1,
	'lib/components/SegmentsPanel.svelte': 3,
	'lib/components/SocialDiscover.svelte': 1,
	'lib/components/StravaClubsSection.svelte': 1,
	'routes/challenges/[id]/+page.svelte': 1,
	'routes/clubs/[slug]/+page.svelte': 4,
	'routes/clubs/[slug]/events/[id]/+page.svelte': 3,
	'routes/dashboard/DashboardView.svelte': 1,
	'routes/gym/routines/[id]/+page.svelte': 1,
	'routes/gym/routines/library/[id]/+page.svelte': 1,
	'routes/history/+page.svelte': 1,
	'routes/messages/[[id]]/+page.svelte': 1,
	'routes/messages/group/[id]/+page.svelte': 1,
	'routes/nutrition/+page.svelte': 2,
	'routes/nutrition/targets/+page.svelte': 2,
	'routes/plans/[id]/+page.svelte': 1,
	'routes/plans/library/[id]/+page.svelte': 1,
	'routes/routes/[id]/+page.svelte': 2,
	'routes/runs/[id]/+page.svelte': 1,
	'routes/segments/[id]/+page.svelte': 2,
	'routes/sessions/[id]/+page.svelte': 2,
	'routes/settings/account/waiting/+page.svelte': 1,
	'routes/settings/devices/+page.svelte': 1,
};

function svelteFiles(dir: string, out: string[] = []): string[] {
	for (const entry of readdirSync(dir, { withFileTypes: true })) {
		const full = resolve(dir, entry.name);
		if (entry.isDirectory()) svelteFiles(full, out);
		else if (entry.name.endsWith('.svelte')) out.push(full);
	}
	return out;
}

test('unhandedButtons: a retry or clear button without handsFocus is found', () => {
	assert.equal(unhandedButtons(`<button type="button" onclick={load}>{m('parks.retry')}</button>`).length, 1);
	assert.equal(
		unhandedButtons(`<button onclick={() => void loadCourses()} data-testid="x">\n\t{m('filterBar.clearSearch')}\n</button>`).length,
		1,
	);
	assert.equal(unhandedButtons(`<button onclick={clearFilters}>{m('races.clearFilters')}</button>`).length, 1);
});

test('unhandedButtons: handsFocus, another label, or no handler passes', () => {
	assert.deepEqual(unhandedButtons(`<button onclick={handsFocus(load, '#h')}>{m('parks.retry')}</button>`), []);
	assert.deepEqual(unhandedButtons(`<button onclick={() => (open = true)}>{m('races.submitRace')}</button>`), []);
	assert.deepEqual(unhandedButtons(`<button type="submit">{m('common.retry')}</button>`), []);
});

test('unhandedButtons: a label through an alias of m is found, another function named like one is not', () => {
	const importing = (as: string) => `<script>import { ${as} } from '#lib/i18n/store.svelte.ts';</script>`;
	for (const [as, call] of [
		['m as t', 't'],
		['m as tr', 'tr'],
		['currentLocale, m as t', 't'],
		['m as say, currentLocale', 'say'],
	]) {
		const button = `<button onclick={load}>{${call}('runs.retry')}</button>`;
		assert.equal(unhandedButtons(importing(as) + button).length, 1, as);
	}
	assert.deepEqual(unhandedButtons(`${importing('m')}<button onclick={load}>{t('runs.retry')}</button>`), []);
});

/// Every `#id` and `[data-testid="x"]` a `handsFocus` or `handsFocusOnLeave`
/// call names, for the calls that name their targets in place.
function namedTargets(source: string): string[] {
	const names: string[] = [];
	for (const call of source.matchAll(/\bhandsFocus(?:OnLeave)?\(/g)) {
		let depth = 1;
		let end = call.index + call[0].length;
		while (end < source.length && depth > 0) {
			if (source[end] === '(') depth++;
			else if (source[end] === ')') depth--;
			end++;
		}
		for (const literal of source.slice(call.index, end).matchAll(/'([^'\n]*)'/g)) {
			for (const name of literal[1].matchAll(/^#([\w-]+)|\[data-testid="([\w-]+)"\]/g)) names.push(name[1] ?? name[2]);
		}
	}
	return names;
}

test('every id and test id a focus target names is on some page', () => {
	const sources = svelteFiles(SRC).map((file) => readFileSync(file, 'utf8'));
	const targets = new Set(sources.flatMap(namedTargets));
	assert.ok(targets.size > 50, `only ${targets.size} named targets were read`);
	const written = new Set(
		sources.flatMap((s) => [...s.matchAll(/(?:\bid|\b\w*[tT]est-?[iI]d|\b\w+Id)=?[:=]?\s*["'{`]+([\w-]+)/g)].map((m) => m[1])),
	);
	assert.deepEqual([...targets].filter((name) => !written.has(name)), []);
});

export function countProblems(
	found: Record<string, string[]>,
	unmigrated: Record<string, number>,
	keepsFocus: Record<string, { count: number; why: string }>,
): string[] {
	const problems: string[] = [];
	for (const file of new Set([...Object.keys(found), ...Object.keys(unmigrated), ...Object.keys(keepsFocus)])) {
		const hits = found[file] ?? [];
		const owed = unmigrated[file] ?? 0;
		const kept = keepsFocus[file]?.count ?? 0;
		if (hits.length > owed + kept) {
			problems.push(
				`${file}: ${hits.length} retry/clear button(s) without handsFocus (UNMIGRATED ${owed}, KEEPS_FOCUS ${kept}). ` +
					`Wrap the handler: onclick={handsFocus(action, target)}.\n    ${hits.join('\n    ')}`,
			);
		} else if (hits.length < owed + kept) {
			problems.push(
				`${file}: UNMIGRATED ${owed} and KEEPS_FOCUS ${kept}, found ${hits.length}. Lower the count, or remove the entry at zero.`,
			);
		}
	}
	return problems;
}

test('countProblems: a listed file is held to its count, over and under', () => {
	const kept = { 'a.svelte': { count: 1, why: 'stays' } };
	assert.deepEqual(countProblems({ 'a.svelte': ['x'] }, {}, kept), []);
	assert.equal(countProblems({ 'a.svelte': ['x', 'y'] }, {}, kept).length, 1);
	assert.equal(countProblems({}, {}, kept).length, 1);
	assert.deepEqual(countProblems({ 'a.svelte': ['x', 'y'] }, { 'a.svelte': 1 }, kept), []);
	assert.equal(countProblems({ 'b.svelte': ['x'] }, {}, kept).length, 2);
	assert.equal(countProblems({}, { 'b.svelte': 1 }, {}).length, 1);
});

test('a retry or clear button hands focus on when its press removes it', () => {
	const found: Record<string, string[]> = {};
	for (const file of svelteFiles(SRC)) {
		const hits = unhandedButtons(readFileSync(file, 'utf8'));
		if (hits.length > 0) found[relative(SRC, file)] = hits;
	}
	for (const [file, { count, why }] of Object.entries(KEEPS_FOCUS)) {
		assert.ok(count > 0 && why.length > 0, `${file}: KEEPS_FOCUS needs a count and a reason`);
	}
	assert.deepEqual(countProblems(found, UNMIGRATED, KEEPS_FOCUS), []);
});
