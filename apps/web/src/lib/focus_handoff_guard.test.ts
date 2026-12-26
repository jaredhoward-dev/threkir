/// A control that removes itself hands focus on (WCAG 2.4.3, decisions
/// § 3342). A Retry beside a failure, a "Clear search" or "Clear filters"
/// inside the empty state it ends: the press unmounts the button, and
/// without `handsFocus` (util/focus_handoff.ts) focus falls to the page
/// body. This reads every `<button>` under src/ that names a retry or clear
/// message, through `m` or whatever name the file imports it under (`t`,
/// `tr`), and fails one whose handler does not go through `handsFocus`.
///
/// `UNMIGRATED` counts, per file, the buttons that predate the rule and have
/// not been moved, nearly all in files other open pull requests hold. It is
/// not an exemption list: a count may only go
/// down, and a file that reaches zero must leave the map. A button that
/// keeps focus without the wrapper, because it stays on the page after its
/// press or its own handler moves focus, goes in `KEEPS_FOCUS` with the
/// reason and how many of the file's buttons the reason covers, so one added
/// later is still caught (decisions § 3359).
///
/// Dismiss, remove, unhide, show-more and load-more buttons are read the same
/// way (decisions § 3385), a chip or a row's own button through
/// `handsFocusToNext`. One that only opens something (`removing = row`) is
/// passed over: the dialog hands focus back.
///
/// A second rule covers the button that stays but disables itself while it
/// works (decisions § 3370): the browser drops focus from a disabled button
/// just the same. A retry, load-more, refresh or check-now button says
/// `aria-disabled` and returns early in its handler, never `disabled`. So does a
/// follow, kudos, reaction, RSVP, mute or push button for its own request
/// (`disabled` still says what the viewer may not do), and a third rule fails
/// an `aria-disabled` button whose handler does not refuse the second press.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const SRC = resolve(dirname(fileURLToPath(import.meta.url)), '..');

function messageNames(source: string): string[] {
	return ['m', ...[...source.matchAll(/\bm as (\w+)/g)].map(([, alias]) => alias)];
}

/// A key counts by its last word, so `parks.retry` and `nutrition.searchRetry`
/// both do.
function labelEndingIn(source: string, words: string): RegExp {
	return new RegExp(`\\b(?:${messageNames(source).join('|')})\\(\\s*'[\\w.]*(?:${words})'`, 'i');
}

const SELF_REMOVING = 'retry|tryAgain|clear(?:Search|Filters|CourseFilters|All)?';
const REMOVES_ITSELF = '(?:[\\w.]*[._])?\\w*(?:dismiss|remove|unhide|showMore|loadMore|loadEarlier)\\w*';
const OPENS_SOMETHING = /\bonclick=\{\(\) => \(\w+ = (?!null\b|false\b|\[\]|\w+\.filter\()/;
const TOGGLES =
	'\\w*(?:kudos|follow|unfollow|like|unlike|react|reaction|rsvp|imIn|imGoing|cantMakeIt|mute|archive|pin|push|notifications)(?:Name|Comment|With|Profile)?';
const ITS_OWN_REQUEST = /busy|saving|loading|placing|updating/i;
const WORKS_IN_PLACE = 'retry|tryAgain|load(?:More|Earlier|Older)|refresh|check(?:Now|Again)';

export function unhandedButtons(source: string): string[] {
	const out: string[] = [];
	const label = labelEndingIn(source, SELF_REMOVING);
	const removes = labelEndingIn(source, REMOVES_ITSELF);
	for (const [button] of source.matchAll(/<button\b[\s\S]*?<\/button\s*>/g)) {
		if (!label.test(button) && (!removes.test(button) || OPENS_SOMETHING.test(button))) continue;
		if (!/\bonclick=/.test(button)) continue;
		if (/\bonclick=\{handsFocus(?:ToNext)?\(/.test(button)) continue;
		out.push(button.replace(/\s+/g, ' ').slice(0, 140));
	}
	return out;
}

export function selfDisablingButtons(source: string): string[] {
	const label = labelEndingIn(source, WORKS_IN_PLACE);
	const toggles = labelEndingIn(source, TOGGLES);
	return [...source.matchAll(/<button\b[\s\S]*?<\/button\s*>/g)]
		.map(([button]) => button)
		.filter((button) => {
			const disabled = /\s(?:disabled=\{([^}]*)\}|\{(disabled)\})/.exec(button);
			if (!disabled) return false;
			return label.test(button) || (toggles.test(button) && ITS_OWN_REQUEST.test(disabled[1] ?? ''));
		})
		.map((button) => button.replace(/\s+/g, ' ').slice(0, 140));
}

/// Buttons that say `aria-disabled` while a flag is up and whose handler never
/// reads that flag before it starts: `disabled` used to stop the second press,
/// and a form's Enter with it.
export function unrefusedPresses(source: string): string[] {
	const out: string[] = [];
	for (const { 0: button, index } of source.matchAll(/<button\b[\s\S]*?<\/button\s*>/g)) {
		const flags = /\baria-disabled=\{([^}]*)\}/.exec(button)?.[1].match(/(?<![.\w'])[a-z]\w*/gi) ?? [];
		const busy = flags.filter((name) => !/draft|body/i.test(name) && new RegExp(`\\blet ${name} = \\$state`).test(source));
		if (busy.length === 0) continue;
		const submits = /\btype="submit"/.test(button) && !/\bonclick=/.test(button);
		const handler = submits
			? source.slice(source.lastIndexOf('onsubmit={', index), index).split('\n')[0]
			: button.slice(button.indexOf('onclick={'));
		const bodies = [...new Set(handler.match(/\b[a-z]\w*/gi) ?? [])].flatMap((name) => {
			const start = source.search(new RegExp(`\\bfunction ${name}\\(`));
			return start < 0 ? [] : [source.slice(start, source.indexOf('\n\t}', start))];
		});
		const refuses = [handler, ...bodies].some((body) =>
			busy.every((name) => new RegExp(`if \\([^;{]*\\b${name}\\b[^;{]*\\) return|\\b${name} \\?`).test(body)),
		);
		if (!refuses) out.push(button.replace(/\s+/g, ' ').slice(0, 140));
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
	'lib/components/RunSocial.svelte': { count: 1, why: 'a reaction is a toggle: the same button stays, renamed' },
	'routes/admin/club-verification/+page.svelte': { count: 1, why: OWN_HANDLER },
	'routes/admin/earnings/+page.svelte': { count: 1, why: OWN_HANDLER },
	'routes/admin/home-metrics/+page.svelte': { count: 2, why: OWN_HANDLER },
	'routes/admin/park-alerts/+page.svelte': { count: 1, why: OWN_HANDLER },
	'routes/admin/park-alerts/activity/+page.svelte': { count: 1, why: OWN_HANDLER },
	'routes/admin/reports/+page.svelte': { count: 1, why: OWN_HANDLER },
	'routes/admin/signal-quality/+page.svelte': { count: 2, why: OWN_HANDLER },
	'routes/dashboard/DashboardView.svelte': { count: 1, why: 'it reloads the whole page' },
	'routes/explore/+page.svelte': { count: 1, why: 'saving a route is a toggle: the same button stays, renamed' },
	'routes/routes/new/+page.svelte': {
		count: 1,
		why: 'Clear only disables itself, and focusAddPointAfter moves focus to Add point',
	},
};

/// Buttons that still use `disabled` while they work, per file. As with
/// `UNMIGRATED`, a count may only go down.
const SELF_DISABLING: Record<string, number> = {
	'lib/components/EventEditor.svelte': 1,
	'lib/components/GymSessionRunner.svelte': 1,
	'routes/clubs/[slug]/+page.svelte': 4,
	'routes/clubs/[slug]/events/[id]/+page.svelte': 4,
	'routes/routes/[id]/+page.svelte': 1,
	'routes/sessions/[id]/+page.svelte': 1,
	'routes/settings/devices/+page.svelte': 2,
	'routes/settings/gear/+page.svelte': 1,
};

const UNMIGRATED: Record<string, number> = {
	'lib/components/CourseAlerts.svelte': 2,
	'lib/components/EventEditor.svelte': 2,
	'lib/components/GymEditor.svelte': 2,
	'lib/components/GymSessionRunner.svelte': 1,
	'lib/components/NearYouSection.svelte': 1,
	'lib/components/RaceCourseTools.svelte': 2,
	'lib/components/RouteConditions.svelte': 1,
	'lib/components/RouteMarkerEditor.svelte': 1,
	'lib/components/RoutePhotos.svelte': 1,
	'lib/components/RoutineEditor.svelte': 2,
	'lib/components/SegmentsPanel.svelte': 3,
	'lib/components/SessionPlanEditor.svelte': 2,
	'lib/components/SocialDiscover.svelte': 1,
	'lib/components/StravaClubsSection.svelte': 1,
	'routes/challenges/[id]/+page.svelte': 1,
	'routes/clubs/[slug]/+page.svelte': 5,
	'routes/clubs/[slug]/events/[id]/+page.svelte': 6,
	'routes/gym/routines/[id]/+page.svelte': 1,
	'routes/gym/routines/library/[id]/+page.svelte': 1,
	'routes/history/+page.svelte': 1,
	'routes/nutrition/+page.svelte': 5,
	'routes/nutrition/targets/+page.svelte': 2,
	'routes/plans/[id]/+page.svelte': 1,
	'routes/plans/library/[id]/+page.svelte': 1,
	'routes/races/+page.svelte': 1,
	'routes/routes/[id]/+page.svelte': 3,
	'routes/runs/[id]/+page.svelte': 3,
	'routes/segments/[id]/+page.svelte': 2,
	'routes/sessions/[id]/+page.svelte': 2,
	'routes/settings/account/waiting/+page.svelte': 1,
	'routes/settings/devices/+page.svelte': 1,
	'routes/settings/gear/+page.svelte': 1,
	'routes/settings/privacy/+page.svelte': 1,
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

test('unhandedButtons: a closing tag broken over a line ends its own button', () => {
	const two = `<button onclick={load}>{m('a.retry')}</button\n>\n<button onclick={handsFocus(go, '#h')}>{m('b.retry')}</button>`;
	assert.equal(unhandedButtons(two).length, 1);
	assert.deepEqual(selfDisablingButtons(`<button onclick={go}>{m('a.retry')}</button\n><button disabled={b}>{m('a.save')}</button>`), []);
});

test('unhandedButtons: a key ending in a compound word is found, one that only contains it is not', () => {
	for (const key of ['nutrition.templatesRetry', 'collections.nearClear', 'prefs.nearbyAreaClear', 'x.listClearFilters']) {
		assert.equal(unhandedButtons(`<button onclick={go}>{m('${key}')}</button>`).length, 1, key);
	}
	for (const key of ['routeNew.clearTitle', 'sync.retryLater', 'retry.settings']) {
		assert.deepEqual(unhandedButtons(`<button onclick={go}>{m('${key}')}</button>`), [], key);
	}
});

test('selfDisablingButtons: disabled on a button that works in place is found, aria-disabled is not', () => {
	const more = (attrs: string) => `<button onclick={more} ${attrs}>{busy ? m('shell.loading') : m('feed.loadMore')}</button>`;
	assert.equal(selfDisablingButtons(more('disabled={busy}')).length, 1);
	assert.equal(selfDisablingButtons(more('{disabled}')).length, 1);
	assert.deepEqual(selfDisablingButtons(more('aria-disabled={busy}')), []);
	assert.deepEqual(selfDisablingButtons(`<button disabled={busy}>{m('common.save')}</button>`), []);
});

test('unhandedButtons: a dismiss, remove or show-more button is found, one that opens a dialog is not', () => {
	const button = (key: string, action: string) => `<button onclick={${action}}>{m('${key}')}</button>`;
	for (const [key, action] of [
		['planBreak.dismiss', 'dismiss'],
		['routeDetail.removeTag', '() => removeTag(t)'],
		['messages.photoRemove', 'clearPhoto'],
		['runs.showMore', 'more'],
		['runDetail.dismiss', '() => (choices = [])'],
		['runDetail.dismiss', '() => (suggested = null)'],
		['routeNew.allowStreetRemove', '() => (streets = streets.filter((s) => s !== street))'],
	]) {
		assert.equal(unhandedButtons(button(key, action)).length, 1, `${key} ${action}`);
	}
	assert.deepEqual(unhandedButtons(button('safety.remove', '() => (removing = contact)')), []);
	assert.deepEqual(unhandedButtons(button('clubLogo.remove', '() => (showConfirm = true)')), []);
	assert.deepEqual(unhandedButtons(button('a.remove', "handsFocusToNext(() => remove(x), '.x')")), []);
});

test('selfDisablingButtons: a follow or kudos button is held to its own request only', () => {
	const follow = (attrs: string) => `<button onclick={follow} ${attrs}>{m('profile.follow')}</button>`;
	assert.equal(selfDisablingButtons(follow('disabled={!auth.loggedIn || followBusy}')).length, 1);
	assert.deepEqual(selfDisablingButtons(follow('disabled={!auth.loggedIn} aria-disabled={followBusy}')), []);
});

test('unrefusedPresses: the handler reads every flag its button is aria-disabled for', () => {
	const page = (guard: string, button: string) =>
		`<script>\n\tlet busy = $state(false);\n\tlet sending = $state(false);\n\tasync function go() {\n\t\t${guard}\n\t\tbusy = true;\n\t}\n</script>\n${button}`;
	const click = '<button onclick={go} aria-disabled={busy}>x</button>';
	assert.equal(unrefusedPresses(page('', click)).length, 1);
	assert.deepEqual(unrefusedPresses(page('if (!item || busy) return;', click)), []);
	assert.deepEqual(unrefusedPresses(page('', '<button onclick={() => (busy ? undefined : go())} aria-disabled={busy}>x</button>')), []);
	assert.equal(unrefusedPresses(page('if (busy) return;', '<button onclick={go} aria-disabled={busy || sending}>x</button>')).length, 1);
	const form = '<form onsubmit={(e) => { e.preventDefault(); go(); }}>\n<button type="submit" aria-disabled={busy}>x</button></form>';
	assert.equal(unrefusedPresses(page('', form)).length, 1);
	assert.deepEqual(unrefusedPresses(page('if (busy) return;', form)), []);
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
	fault = 'retry/clear button(s) without handsFocus',
	fix = 'Wrap the handler: onclick={handsFocus(action, target)}.',
): string[] {
	const problems: string[] = [];
	for (const file of new Set([...Object.keys(found), ...Object.keys(unmigrated), ...Object.keys(keepsFocus)])) {
		const hits = found[file] ?? [];
		const owed = unmigrated[file] ?? 0;
		const kept = keepsFocus[file]?.count ?? 0;
		if (hits.length > owed + kept) {
			problems.push(
				`${file}: ${hits.length} ${fault} (UNMIGRATED ${owed}, KEEPS_FOCUS ${kept}). ` +
					`${fix}\n    ${hits.join('\n    ')}`,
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

test('a button that works in place says aria-disabled, so the press that starts it keeps focus', () => {
	const found: Record<string, string[]> = {};
	for (const file of svelteFiles(SRC)) {
		const hits = selfDisablingButtons(readFileSync(file, 'utf8'));
		if (hits.length > 0) found[relative(SRC, file)] = hits;
	}
	assert.deepEqual(
		countProblems(
			found,
			SELF_DISABLING,
			{},
			'retry/load-more/refresh button(s) that disable themselves',
			'Use aria-disabled={busy} and return early from the handler while busy.',
		),
		[],
	);
});

test('an aria-disabled button refuses the press it used to be disabled for', () => {
	const found: Record<string, string[]> = {};
	for (const file of svelteFiles(SRC)) {
		const hits = unrefusedPresses(readFileSync(file, 'utf8'));
		if (hits.length > 0) found[relative(SRC, file)] = hits;
	}
	assert.deepEqual(found, {});
});
