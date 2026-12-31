// Every field on the forms in FORMS has a visible label that stays when the
// field is filled in (conventions § Every field has a visible label,
// decisions § 3250). A placeholder or an `aria-label` alone names the field for
// a screen reader and leaves a sighted reader with nothing once they type.
//
// A control passes when one of these is true:
// Content means content a sighted reader gets: text that sits only inside an
// `sr-only` or `visually-hidden` element is not a visible label, whether the
// element is the `<label>`, a `<legend>`, a `field-label` or a span inside one.
//
//  - it is the first control inside a `<label>` that has content of its own
//    (a label names one control, so a second box inside it is unnamed; the
//    other branch of an `{#if}` is the same one control);
//  - its `id` is the target of a `<label for>` with content, or of a
//    `MetricLabel`'s `labelFor`;
//  - its `aria-labelledby` names an element with content and a fixed id,
//    such as one heading over a column of controls (decisions § 3444). The name
//    of the control's own row is not enough;
//  - it is a cell of a set grid: it carries an `aria-label`, sits inside a
//    GRID_ROW, and the file has a caption row (GRID_HEAD holding GRID_CAP).
//    The guard checks that the caption row exists, not which cell it is over.
//  - it is one box of a field made of several: it carries an `aria-label`, and
//    the innermost `<fieldset>` or `role="group"` around it has a visible name
//    and holds another such box that can be on screen beside it. A box a rule
//    above already names, or one in another branch of the same `{#if}`, is not
//    that other box (decisions § 3496). The name is the fieldset's own
//    `<legend>`, or for a `role="group"` a `field-label` with content that is
//    in no nested group and no `<label>`. A lone field under a legend is an
//    ordinary field and owes a label of its own.
//
// A `PasswordInput` is a control like any other: the component draws one
// `<input>` and takes its `id`, so it owes a `<label for>` on the page.
//
// A control nobody sees (`type="hidden"`, or a file input with `hidden` whose
// button opens it) owes nothing (decisions § 3429).
//
// A scrubber that moves the position of a player (a flyover, a route preview)
// is exempt when it is named in PLAYER_SCRUBBERS and keeps the three things
// that stand in for the label: an accessible name, an `aria-valuetext` built
// by a distance or time formatter, and a visible readout of the same position
// beside it (decisions § 3640).
//
// FORMS is the boundary of what was swept, not the app's: add a form here and
// the test names every control on it that owes a label.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const SRC = join(dirname(fileURLToPath(import.meta.url)), '..');

const FORMS = [
	'lib/components/AvatarCropDialog.svelte',
	'lib/components/ChallengeEditor.svelte',
	'lib/components/ChallengeInviteLink.svelte',
	'lib/components/CheckpointManager.svelte',
	'lib/components/ClubVerificationCard.svelte',
	'lib/components/ClubPhotos.svelte',
	'lib/components/CoachAssistPanel.svelte',
	'lib/components/CoachPlanEditCard.svelte',
	'lib/components/ConfirmDialog.svelte',
	'lib/components/ConnectorLevelPicker.svelte',
	'lib/components/CourseAlerts.svelte',
	'lib/components/CoursePreview3D.svelte',
	'lib/components/DateOfBirthInput.svelte',
	'lib/components/DriveCourseButton.svelte',
	'lib/components/EventEditor.svelte',
	'lib/components/FundraiserEditor.svelte',
	'lib/components/GearBackfillModal.svelte',
	'lib/components/GymEditor.svelte',
	'lib/components/GymExecutionBand.svelte',
	'lib/components/PlanAiAdjust.svelte',
	'lib/components/PlanBreakCard.svelte',
	'lib/components/PlanCalendarFeedCard.svelte',
	'lib/components/PlanEditor.svelte',
	'lib/components/PlanMetaEditor.svelte',
	'lib/components/PrivacyZonePicker.svelte',
	'lib/components/RaceCourseTools.svelte',
	'lib/components/RaceImportDialog.svelte',
	'lib/components/RaceListingEditor.svelte',
	'lib/components/RaceStartModeFields.svelte',
	'lib/components/RaceStartModePanel.svelte',
	'lib/components/ReportDialog.svelte',
	'lib/components/RouteConditions.svelte',
	'lib/components/RouteMarkerEditor.svelte',
	'lib/components/RoutePhotos.svelte',
	'lib/components/RoutePreviewScrubber.svelte',
	'lib/components/RoutineEditor.svelte',
	'lib/components/RunEditor.svelte',
	'lib/components/RunGearChips.svelte',
	'lib/components/RunPhotos.svelte',
	'lib/components/RunRaceResult.svelte',
	'lib/components/SeasonPlanner.svelte',
	'lib/components/SegmentsPanel.svelte',
	'lib/components/SessionCheckinPrompt.svelte',
	'lib/components/SessionPlanEditor.svelte',
	'lib/components/StravaClubsSection.svelte',
	'lib/components/StreamerOverlayCard.svelte',
	'lib/components/parks/BoardFlagDialog.svelte',
	'lib/components/parks/ParkCourseActivityDialog.svelte',
	'lib/components/parks/ParkCourseAppealDialog.svelte',
	'lib/components/parks/ParkCourseReportDialog.svelte',
	'lib/components/WorkoutEditor.svelte',
	'routes/admin/club-verification/+page.svelte',
	'routes/admin/park-alerts/+page.svelte',
	'routes/admin/reports/+page.svelte',
	'routes/auth/confirm-age/+page.svelte',
	'routes/auth/reset/+page.svelte',
	'routes/clubs/[slug]/events/[id]/board/+page.svelte',
	'routes/clubs/[slug]/+page.svelte',
	'routes/clubs/join/[token]/+page.svelte',
	'routes/coaching/athletes/[id]/+page.svelte',
	'routes/fundraisers/[id]/+page.svelte',
	'routes/gym/routines/[id]/+page.svelte',
	'routes/login/+page.svelte',
	'routes/onboarding/+page.svelte',
	'routes/plans/[id]/+page.svelte',
	'routes/plans/library/[id]/+page.svelte',
	'routes/plans/new/+page.svelte',
	'routes/routes/[id]/+page.svelte',
	'routes/routes/[id]/roadbook/+page.svelte',
	'routes/routes/new/+page.svelte',
	'routes/runs/[id]/+page.svelte',
	'routes/safety/confirm/+page.svelte',
	'routes/sessions/[id]/+page.svelte',
	'routes/settings/account/data/+page.svelte',
	'routes/settings/body/+page.svelte',
	'routes/settings/display/+page.svelte',
	'routes/settings/gear/+page.svelte',
	'routes/settings/notifications/+page.svelte',
	'routes/settings/privacy/+page.svelte',
	'routes/settings/recording/+page.svelte',
	'routes/settings/safety/+page.svelte',
	'routes/settings/training/+page.svelte',
	'routes/settings/upgrade/+page.svelte'
];

// Controls on a registered form that have no visible label and wait on one
// open owner question (#1686): is a toolbar filter exempt, as a search field
// is? Until it is answered the guard neither passes them as labelled nor makes
// this sweep decide. `control` is text from the control's own tag. An entry
// fails once its control has a visible label or is gone, so the list can only
// shrink; it is not a place for a form field that simply has no label yet.
const TOOLBAR_FILTERS_AWAITING_OWNER: Record<string, { control: string; why: string }[]> = {
	'routes/settings/gear/+page.svelte': [
		{
			control: 'bind:value={rotationFilter}',
			why: 'the rotation filter on the gear list bar; its only label is sr-only'
		}
	]
};

// A one-box composer whose send button says what it is needs no label
// (conventions § Every field has a visible label).
const COMPOSERS: typeof TOOLBAR_FILTERS_AWAITING_OWNER = {
	'routes/clubs/[slug]/+page.svelte': [
		{ control: 'bind:value={draftPost}', why: 'the club post box, beside its Post button' }
	]
};

// A player's scrubber: no visible label, and none owed while `scrubberFaults`
// finds nothing. `readout` is the `data-testid` of the visible position beside
// it.
const PLAYER_SCRUBBERS: Record<string, { control: string; readout: string; why: string }[]> = {
	'lib/components/CoursePreview3D.svelte': [
		{
			control: 'max={path.totalM}',
			readout: 'course-preview-readout',
			why: 'the flyover scrubber, beside Play and the distance readout'
		}
	],
	'lib/components/RoutePreviewScrubber.svelte': [
		{
			control: 'value={fraction}',
			readout: 'scrubber-reached',
			why: 'the route preview scrubber, under its title and the distance reached'
		}
	]
};

const VALUE_FORMATTERS = /\bformat(Distance|Duration|Elapsed|Clock|Time)\w*\(/;

const CONTROLS = new Set(['input', 'select', 'textarea', 'PasswordInput']);
const VOID = new Set(['input', 'br', 'hr', 'img', 'meta', 'link', 'source', 'track', 'wbr', 'col']);
const GRID_ROW = 'set-row';
const GRID_HEAD = 'set-head';
const GRID_CAP = 'set-cap';
const GROUP_NAME = 'field-label';
const HIDDEN = ['sr-only', 'visually-hidden'];

interface El {
	name: string;
	attrs: string;
	start: number;
	bodyStart: number;
	end: number;
	ancestors: El[];
}

function blank(source: string, re: RegExp): string {
	return source.replace(re, (m) => m.replace(/[^\n]/g, ' '));
}

function markup(source: string): string {
	let out = blank(source, /<script[\s\S]*?<\/script(?=[\s/>])[^>]*>/g);
	out = blank(out, /<style[\s\S]*?<\/style(?=[\s/>])[^>]*>/g);
	return blank(out, /<!--[\s\S]*?-->/g);
}

/** Index just past the `>` that closes the tag opened at `from`, reading
 * `{…}` expressions and quoted values as opaque (an arrow function in a
 * handler carries a `>` of its own). */
function tagEnd(src: string, from: number): number {
	let depth = 0;
	let quote = '';
	for (let i = from; i < src.length; i++) {
		const c = src[i];
		if (quote) {
			if (c === quote) quote = '';
		} else if (depth > 0) {
			if (c === '{') depth++;
			else if (c === '}') depth--;
		} else if (c === '"' || c === "'") quote = c;
		else if (c === '{') depth++;
		else if (c === '>') return i + 1;
	}
	return src.length;
}

function parse(source: string): El[] {
	const src = markup(source);
	const all: El[] = [];
	const stack: El[] = [];
	const open = /<(\/?)([A-Za-z][\w.:-]*)/g;
	let m: RegExpExecArray | null;
	while ((m = open.exec(src))) {
		const name = m[2];
		const end = tagEnd(src, m.index + m[0].length);
		open.lastIndex = end;
		if (m[1]) {
			const at = stack.map((e) => e.name).lastIndexOf(name);
			if (at === -1) continue;
			for (const closed of stack.splice(at)) closed.end = m.index;
			continue;
		}
		const attrs = src.slice(m.index + m[0].length, end - 1);
		const el: El = { name, attrs, start: m.index, bodyStart: end, end, ancestors: [...stack] };
		all.push(el);
		if (!VOID.has(name) && !attrs.trimEnd().endsWith('/')) stack.push(el);
	}
	return all;
}

function attr(el: El, name: string): string | null {
	const m = new RegExp(`(?:^|\\s)${name}=`).exec(el.attrs);
	if (!m) return null;
	const from = m.index + m[0].length;
	const first = el.attrs[from];
	if (first === '"' || first === "'") {
		return el.attrs.slice(from + 1, el.attrs.indexOf(first, from + 1));
	}
	if (first !== '{') return el.attrs.slice(from).split(/\s/)[0];
	let depth = 0;
	for (let i = from; i < el.attrs.length; i++) {
		if (el.attrs[i] === '{') depth++;
		else if (el.attrs[i] === '}' && --depth === 0) return el.attrs.slice(from, i + 1);
	}
	return el.attrs.slice(from);
}

/// A class the element always has. `class={['a b', { c: on }]}`, the form a
/// conditional class gives the attribute, has the ones its leading string
/// lists; a conditional class is not one, as a `class:` directive never was.
function hasClass(el: El, cls: string): boolean {
	const value = attr(el, 'class') ?? '';
	const listed = /^\{\[\s*(?:'([^']*)'|`([^`]*)`)/.exec(value);
	const fixed = listed ? (listed[1] ?? listed[2].replace(/\$\{[^}]*\}/g, ' ')) : value;
	return fixed.split(/\s+/).includes(cls);
}

function hidden(el: El): boolean {
	return HIDDEN.some((cls) => hasClass(el, cls));
}

/** True when the element holds something a reader sees: text or an
 * expression, once every nested control (a select's options included) and
 * everything inside a screen-reader-only descendant is taken out. */
function hasContent(el: El, src: string, els: El[]): boolean {
	if (hidden(el)) return false;
	const unseen = els.filter(
		(d) => d.ancestors.includes(el) && (hidden(d) || CONTROLS.has(d.name))
	);
	let body = '';
	let i = el.bodyStart;
	while (i < el.end) {
		const skip = unseen.find((d) => d.start === i);
		if (skip) i = Math.max(skip.end, skip.bodyStart);
		else if (src[i] === '<' && /[A-Za-z/]/.test(src[i + 1] ?? '')) i = tagEnd(src, i + 1);
		else body += src[i++];
	}
	return body.replace(/\{[#:/@][^}]*\}/g, '').trim().length > 0;
}

/** True when `b`, which comes after `a`, sits in a later branch of an `{#if}`
 * that `a` is in, so only one of the two is ever rendered. Not when an
 * `{#each}` inside `scope` repeats that `{#if}`: each pass can take another
 * branch, as `DateOfBirthInput.svelte`'s month, day and year do. */
function alternatives(a: El, b: El, scope: El, src: string): boolean {
	const openAtA: string[] = [];
	for (const m of src.slice(scope.bodyStart, a.start).matchAll(/\{(?:#(\w+)|\/\w+)/g)) {
		if (m[1]) openAtA.push(m[1]);
		else openAtA.pop();
	}
	let depth = 0;
	let floor = 0;
	let inLaterBranch = false;
	for (const m of src.slice(a.start, b.start).matchAll(/\{([#/]|:else)/g)) {
		if (m[1] === '#') depth++;
		else if (m[1] === '/') {
			if (--depth < floor) {
				floor = depth;
				inLaterBranch = false;
			}
		} else if (depth === floor) inLaterBranch = true;
	}
	const around = openAtA.slice(0, Math.max(0, openAtA.length + floor - 1));
	return inLaterBranch && !around.includes('each');
}

export function unlabelledControls(source: string): string[] {
	const els = parse(source);
	const src = markup(source);
	const labelFor = new Set<string>();
	for (const el of els) {
		if (el.name === 'label' && hasContent(el, src, els)) {
			const target = attr(el, 'for');
			if (target) labelFor.add(target);
		}
		const metricTarget = attr(el, 'labelFor');
		if (metricTarget) labelFor.add(metricTarget);
	}
	const hasCaptionRow = els.some(
		(el) => hasClass(el, GRID_CAP) && el.ancestors.some((a) => hasClass(a, GRID_HEAD))
	);
	const groupOf = (el: El): El | undefined =>
		[...el.ancestors].reverse().find((a) => a.name === 'fieldset' || attr(a, 'role') === 'group');
	const named = (group: El): boolean =>
		els.some(
			(el) =>
				hasContent(el, src, els) &&
				!el.ancestors.some(hidden) &&
				(group.name === 'fieldset'
					? el.name === 'legend' && el.ancestors.at(-1) === group
					: hasClass(el, GROUP_NAME) &&
						groupOf(el) === group &&
						![el, ...el.ancestors].some((a) => a.name === 'label'))
		);
	const seenIds = new Set(
		els
			.filter(
				(el) =>
					!el.ancestors.some(hidden) &&
					(el.name === 'SectionHeader' ? /\slabel=/.test(el.attrs) : hasContent(el, src, els))
			)
			.map((el) => attr(el, 'id'))
			.filter((name) => name !== null && !name.includes('{'))
	);
	const owesNothing = (el: El): boolean =>
		attr(el, 'type') === 'hidden' || /(?:^|\s)hidden(?=[\s/]|$)/.test(el.attrs);
	const hasOwnLabel = (el: El): boolean => {
		const wrapped = el.ancestors.some(
			(a) =>
				a.name === 'label' &&
				hasContent(a, src, els) &&
				els.every(
					(c) =>
						c.start >= el.start ||
						!CONTROLS.has(c.name) ||
						!c.ancestors.includes(a) ||
						alternatives(c, el, a, src)
				)
		);
		if (wrapped) return true;
		const id = attr(el, 'id');
		if (id && labelFor.has(id)) return true;
		if ((attr(el, 'aria-labelledby') ?? '').split(/\s+/).some((name) => name !== '' && seenIds.has(name))) return true;
		return (
			hasCaptionRow && !!attr(el, 'aria-label') && el.ancestors.some((a) => hasClass(a, GRID_ROW))
		);
	};
	const unlabelled = els.filter((el) => CONTROLS.has(el.name) && !owesNothing(el) && !hasOwnLabel(el));
	const oneOfSeveral = (el: El): boolean => {
		const group = groupOf(el);
		if (!group || !attr(el, 'aria-label') || !named(group)) return false;
		return unlabelled.some(
			(c) =>
				c !== el &&
				attr(c, 'aria-label') &&
				groupOf(c) === group &&
				!(c.start < el.start ? alternatives(c, el, group, src) : alternatives(el, c, group, src))
		);
	};
	return unlabelled
		.filter((el) => !oneOfSeveral(el))
		.map((el) => {
			const line = source.slice(0, el.start).split('\n').length;
			return `line ${line}: <${el.name}${el.attrs.replace(/\s+/g, ' ').slice(0, 80)}>`;
		});
}

/** What a player scrubber is missing of the three things that exempt it from
 * a visible label. `control` is text from the slider's own tag. */
export function scrubberFaults(source: string, control: string, readout: string): string[] {
	const els = parse(source);
	const src = markup(source);
	const slider = els.find((el) => el.name === 'input' && el.attrs.includes(control));
	if (!slider) return [`no <input> carries "${control}"`];
	const faults: string[] = [];
	if (attr(slider, 'type') !== 'range') faults.push('it is not a range slider');
	const inNamingLabel = slider.ancestors.some(
		(a) =>
			a.name === 'label' &&
			els.some((d) => d.ancestors.includes(a) && !CONTROLS.has(d.name) && hasContent({ ...d, attrs: '' }, src, els))
	);
	if (!attr(slider, 'aria-label') && !attr(slider, 'aria-labelledby') && !inNamingLabel) {
		faults.push('it has no accessible name');
	}
	const valueText = attr(slider, 'aria-valuetext');
	if (!valueText) faults.push('it has no aria-valuetext');
	else if (!VALUE_FORMATTERS.test(valueText)) {
		faults.push('its aria-valuetext is not built by a distance or time formatter');
	}
	const shown = els.some(
		(el) =>
			attr(el, 'data-testid') === readout &&
			!el.ancestors.some(hidden) &&
			hasContent(el, src, els) &&
			VALUE_FORMATTERS.test(src.slice(el.bodyStart, el.end))
	);
	if (!shown) faults.push(`no visible readout "${readout}" shows the position as a distance or time`);
	return faults;
}

test('a player scrubber is exempt only with a name, a readable value and a visible readout', () => {
	const scrubber = (tag: string, beside = `<p data-testid="at">{formatDistance(d)}</p>`) =>
		scrubberFaults(`<button>{t('play')}</button>${tag}${beside}`, 'value={d}', 'at');
	const full = `<input type="range" value={d} aria-label={t('a')} aria-valuetext={t('of', { done: formatDistance(d) })} />`;
	assert.deepEqual(scrubber(full), []);
	assert.deepEqual(
		scrubber(
			`<label><span class="visually-hidden">{t('a')}</span><input type="range" value={d} aria-valuetext={formatDuration(d)} /></label>`
		),
		[],
		'a hidden label still names it'
	);
	assert.deepEqual(scrubber(full.replace(` aria-label={t('a')}`, '')), ['it has no accessible name']);
	assert.deepEqual(
		scrubber(`<label><input type="range" value={d} aria-valuetext={formatDistance(d)} /></label>`),
		['it has no accessible name'],
		'an empty label names nothing'
	);
	assert.deepEqual(
		scrubber(`<input type="range" value={d} aria-label={t('a')} aria-valuetext={String(d)} />`),
		['its aria-valuetext is not built by a distance or time formatter']
	);
	assert.deepEqual(
		scrubber(`<input type="range" value={d} aria-label={t('a')} />`),
		['it has no aria-valuetext']
	);
	assert.deepEqual(scrubber(full, ''), ['no visible readout "at" shows the position as a distance or time']);
	assert.deepEqual(
		scrubber(full, `<p class="sr-only" data-testid="at">{formatDistance(d)}</p>`),
		['no visible readout "at" shows the position as a distance or time'],
		'a readout only a screen reader gets is not beside the slider'
	);
	assert.deepEqual(
		scrubber(full, `<p data-testid="at">{d}</p>`),
		['no visible readout "at" shows the position as a distance or time'],
		'a bare number is not a readout'
	);
	assert.deepEqual(
		scrubber(`<input type="text" value={d} aria-label={t('a')} aria-valuetext={formatDistance(d)} />`),
		['it is not a range slider']
	);
	assert.deepEqual(scrubberFaults('<p>hi</p>', 'value={d}', 'at'), ['no <input> carries "value={d}"']);
});

for (const [file, entries] of Object.entries(PLAYER_SCRUBBERS)) {
	for (const { control, readout, why } of entries) {
		test(`${file}: ${why} keeps what exempts it from a visible label`, () => {
			assert.deepEqual(
				scrubberFaults(readFileSync(join(SRC, file), 'utf8'), control, readout),
				[],
				'A player scrubber owes an accessible name, an aria-valuetext that reads as a ' +
					'distance or time, and a visible readout beside it ' +
					'(docs/architecture/conventions.md § Every field has a visible label).'
			);
		});
	}
}

test('the scanner fails a field named only by its placeholder or aria-label', () => {
	assert.equal(unlabelledControls('<input type="text" placeholder="Exercise name" />').length, 1);
	assert.equal(unlabelledControls(`<input aria-label={t('a')} bind:value={x} />`).length, 1);
	assert.equal(unlabelledControls('<textarea placeholder="Notes"></textarea>').length, 1);
	assert.equal(unlabelledControls('<label><input type="text" /></label>').length, 1);
	assert.equal(unlabelledControls('<label for="b">Name</label><input id="a" />').length, 1);
	assert.equal(
		unlabelledControls(
			`<label class="f"><span class="sr-only">{t('a')}</span><select aria-label={t('a')}></select></label>`
		).length,
		1,
		'screen-reader-only text is not a visible label'
	);
	assert.equal(
		unlabelledControls(`<label><select><option>{t('all')}</option></select></label>`).length,
		1,
		"a select's options are not its label"
	);
	assert.equal(
		unlabelledControls(`<label class="visually-hidden" for="a">{t('a')}</label><input id="a" />`)
			.length,
		1
	);
	assert.equal(
		unlabelledControls(
			`<label class="visually-hidden" for="p">{t('a')}</label><PasswordInput id="p" placeholder={t('a')} />`
		).length,
		1,
		'a password box named by its placeholder over a hidden label'
	);
	assert.equal(
		unlabelledControls(
			`<div role="group"><span class="field-label"><span class="visually-hidden">{t('a')}</span></span>` +
				`<input aria-label="b" /><input aria-label="c" /></div>`
		).length,
		2
	);
	assert.deepEqual(
		unlabelledControls(
			`<label><span>{t('pace')}</span>\n<input placeholder="min" />\n<input placeholder="sec" /></label>`
		),
		['line 3: <input placeholder="sec" />'],
		'a label names only its first control'
	);
	assert.equal(
		unlabelledControls(
			`<label>{t('a')}{#if x}<input />{/if}{#if y}<b></b>{:else}<input />{/if}</label>`
		).length,
		1,
		'two blocks in one label can both render'
	);
	assert.equal(
		unlabelledControls(`<div class="set-row"><input aria-label={t('a')} /></div>`).length,
		1,
		'a grid cell with no caption row has no visible label'
	);
	assert.equal(
		unlabelledControls(`<fieldset><legend>{t('a')}</legend><input placeholder="h" /></fieldset>`)
			.length,
		1,
		'a box under a legend still owes its own aria-label'
	);
	assert.equal(
		unlabelledControls(
			`<fieldset><legend></legend><input aria-label={t('a')} /><input aria-label={t('b')} /></fieldset>`
		).length,
		2
	);
	assert.equal(
		unlabelledControls(
			`<fieldset><legend>Contact</legend><input aria-label="Email" placeholder="Email" /></fieldset>`
		).length,
		1,
		'a lone field under a legend is a placeholder-only field'
	);
	assert.equal(
		unlabelledControls(
			`<fieldset><legend>{t('a')}</legend><input aria-label="b" /><input aria-label="c" />` +
				`<fieldset><legend>{t('d')}</legend><input aria-label="e" /></fieldset></fieldset>`
		).length,
		1,
		'boxes are counted in their innermost group'
	);
	assert.equal(
		unlabelledControls(
			`<fieldset><legend class="visually-hidden">{t('a')}</legend><input aria-label={t('b')} /><input aria-label={t('c')} /></fieldset>`
		).length,
		2,
		'a hidden legend is not a visible name'
	);
	assert.equal(
		unlabelledControls(
			`<div role="group" aria-label={n}><input aria-label={t('a')} /><input aria-label={t('b')} /></div>`
		).length,
		2,
		'a group named only by aria-label has no visible name'
	);
});

test('the scanner passes a wrapped field, a for/id pair and a captioned grid cell', () => {
	assert.deepEqual(unlabelledControls(`<label><span>{t('a')}</span><input /></label>`), []);
	assert.deepEqual(
		unlabelledControls(
			`<label>{t('a')} <span class="sr-only">{t('b')}</span><input /></label>`
		),
		[],
		'hidden text beside visible text leaves the label visible'
	);
	assert.deepEqual(
		unlabelledControls(
			`<label for="{uid}-x"><span>{t('a')}</span></label><div><input id="{uid}-x" onclick={() => go(1)} /></div>`
		),
		[]
	);
	assert.deepEqual(
		unlabelledControls(`<MetricLabel metric="rpe" labelFor="{uid}-rpe" /><input id="{uid}-rpe" />`),
		[]
	);
	assert.deepEqual(
		unlabelledControls(`<label for="p" class="login-label">{t('a')}</label><PasswordInput id="p" bind:value={v} />`),
		[]
	);
	assert.deepEqual(
		unlabelledControls(
			`<div class="set-head"><span class="section-label set-cap">{t('a')}</span></div>` +
				`<div class="set-row wr"><select aria-label={t('a')}><option>1</option></select></div>`
		),
		[]
	);
	assert.deepEqual(
		unlabelledControls(
			`<div class={['set-head', { wr: on }]}><span class="set-cap">{t('a')}</span></div>` +
				`<div class={['set-row', { wr: on }]}><select aria-label={t('a')}><option>1</option></select></div>`
		),
		[],
		'a conditional class beside the static ones'
	);
	assert.deepEqual(
		unlabelledControls(
			`<div class="set-head"><span class="set-cap">{t('a')}</span></div>` +
				`<div class="set-row"><input aria-label={t('gym.w', { unit: u() })} /></div>`
		),
		[]
	);
	assert.deepEqual(
		unlabelledControls(
			`<fieldset><legend>{t('a')} <span class="hint">{u}</span></legend>` +
				`<div class="pace-row"><input aria-label={t('b')} /><input aria-label={t('c')} /></div></fieldset>`
		),
		[]
	);
	assert.deepEqual(
		unlabelledControls(
			`<div role="group" aria-label={name}><span class="field-label" aria-hidden="true">{name}</span>` +
				`<input aria-label={t('a', { step: name })} /><span>:</span><input aria-label={t('b', { step: name })} /></div>`
		),
		[]
	);
	assert.deepEqual(
		unlabelledControls(
			`<label>{t('a')}{#if clock}{#if b}<input type="time" />{/if}{:else}<input type="text" />{/if}</label>`
		),
		[],
		'the two branches of one {#if} are one control'
	);
	assert.deepEqual(unlabelledControls(`<input type="file" accept="image/*" hidden onchange={pick} />`), []);
	assert.equal(unlabelledControls(`<input class="hidden-until" aria-hidden="false" placeholder="a" />`).length, 1);
	assert.deepEqual(unlabelledControls('<script>const a = "<input />";</script><p>hi</p>'), []);
});

test('a box counts toward a field of several only when it is unnamed and can be on screen beside another', () => {
	const pace = (inner: string) => unlabelledControls(`<fieldset><legend>{t('a')}</legend>${inner}</fieldset>`).length;
	const [b, c, d] = ['b', 'c', 'd'].map((n) => `<input aria-label="${n}" />`);
	assert.equal(pace(b + c), 0);
	assert.equal(pace(`{#if x}${b}{:else}${c}{/if}`), 2, 'one branch shows one box');
	assert.equal(pace(`{#if x}${b}{:else if y}${c}{:else}${d}{/if}`), 3);
	assert.equal(pace(`{#if x}${b}${c}{:else}${d}{/if}`), 1, 'the lone box of the other branch');
	assert.equal(pace(`{#if x}${b}{:else}${c}{/if}${d}`), 0, 'a box after the {#if} is beside either branch');
	assert.equal(pace(`{#if x}${b}{/if}{#if y}${c}{/if}`), 0, 'two blocks can both render');
	assert.equal(pace(`{#each parts as p}{#if p}${b}{:else}${c}{/if}{/each}`), 0, 'each pass of a loop can take another branch');
	assert.equal(pace(`{#each parts as p}{p}{/each}{#if x}${b}{:else}${c}{/if}`), 2, 'a loop that is over repeats nothing');
	assert.equal(pace(`{#each parts as p}${b}{:else}${c}{/each}`), 2, 'an empty loop shows only its {:else}');
	assert.equal(
		unlabelledControls(`{#each rows as r}<fieldset><legend>{r}</legend>{#if x}${b}{:else}${c}{/if}</fieldset>{/each}`).length,
		2,
		'a loop around the whole group does not put two boxes in one group'
	);
	assert.equal(
		pace(`<label>{t('b')}<input aria-label="b" /></label><input aria-label="c" placeholder="c" />`),
		1,
		'a box with a label of its own does not make its sibling one of several'
	);
	assert.equal(pace(`<label for="b">{t('b')}</label><input id="b" aria-label="b" />${c}`), 1);
	assert.equal(pace(`<input type="file" hidden aria-label="b" />${c}`), 1, 'nor does a box nobody sees');
	assert.equal(
		unlabelledControls(`<label>{t('a')}{#if x}<input />{:else}<b></b>{/if}<input placeholder="c" /></label>`).length,
		1,
		'a control after the {#if} is not in its other branch'
	);
});

test('a group is named by its own legend or field-label, not by one inside it that names something else', () => {
	const boxes = `<input aria-label="b" /><input aria-label="c" />`;
	const inner = `<fieldset><legend>{t('d')}</legend><input aria-label="e" /><input aria-label="f" /></fieldset>`;
	assert.equal(unlabelledControls(`<fieldset>${boxes}${inner}</fieldset>`).length, 2);
	assert.equal(unlabelledControls(`<fieldset><legend>{t('a')}</legend>${boxes}${inner}</fieldset>`).length, 0);
	assert.equal(
		unlabelledControls(`<fieldset><div><legend>{t('a')}</legend></div>${boxes}</fieldset>`).length,
		2,
		'a legend names only the fieldset it is a direct child of'
	);
	const group = (content: string) => unlabelledControls(`<div role="group">${content}${boxes}</div>`).length;
	assert.equal(group(`<div><span class="field-label">{t('a')}</span></div>`), 0);
	assert.equal(group(`<div role="group"><span class="field-label">{t('d')}</span></div>`), 2);
	assert.equal(group(`<label><span class="field-label">{t('d')}</span><input /></label>`), 2);
	assert.equal(group(`<label class="field-label" for="x">{t('d')}</label><input id="x" />`), 2);
	assert.equal(group(`<div class="sr-only"><span class="field-label">{t('a')}</span></div>`), 2);
});

test('a control under a visible heading that names it passes, a hidden or missing heading does not', () => {
	const page = (heading: string) =>
		unlabelledControls(`${heading}{#each rows as r}<b id="n-{r.id}">{r.name}</b><select aria-labelledby="roles n-{r.id}"></select>{/each}`).length;
	assert.equal(page(`<p id="roles">{t('a')}</p>`), 0);
	assert.equal(page(`<p id="roles" class="sr-only">{t('a')}</p>`), 1);
	assert.equal(page(`<div class="sr-only"><p id="roles">{t('a')}</p></div>`), 1);
	assert.equal(page(`<p id="other">{t('a')}</p>`), 1);
	assert.equal(page(`<SectionHeader label={t('a')} id="roles" />`), 0, 'the shared heading draws its label');
	assert.equal(page(`<div class="sr-only"><SectionHeader label={t('a')} id="roles" /></div>`), 1);
});

test('every toolbar filter awaiting the owner, every composer and every player scrubber is on a registered form', () => {
	for (const file of Object.keys({ ...TOOLBAR_FILTERS_AWAITING_OWNER, ...COMPOSERS, ...PLAYER_SCRUBBERS })) {
		assert.ok(FORMS.includes(file), `${file} is not in FORMS`);
	}
});

for (const file of FORMS) {
	test(`${file}: every field has a visible label`, () => {
		const source = readFileSync(join(SRC, file), 'utf8');
		assert.ok(/<(input|select|textarea|PasswordInput)\b/.test(markup(source)), 'the form has no fields to check');
		let failures = unlabelledControls(source);
		for (const { control, why } of [
			...(TOOLBAR_FILTERS_AWAITING_OWNER[file] ?? []),
			...(COMPOSERS[file] ?? []),
			...(PLAYER_SCRUBBERS[file] ?? [])
		]) {
			const waiting = failures.filter((f) => f.includes(control));
			assert.equal(
				waiting.length,
				1,
				`An exemption names "${control}" (${why}), which now has a visible ` +
					'label or is gone: remove the entry.'
			);
			failures = failures.filter((f) => !f.includes(control));
		}
		assert.deepEqual(
			failures,
			[],
			'Give each field a visible label that stays when it is filled in ' +
				'(docs/architecture/conventions.md § Every field has a visible label).'
		);
	});
}
