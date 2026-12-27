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
//    the innermost `<fieldset>` or `role="group"` around it holds at least two
//    such boxes and has a visible name (a `<legend>` with content, or for a
//    `role="group"` a `field-label` with content). A lone field under a legend
//    is an ordinary field and owes a label of its own.
//
// A control nobody sees (`type="hidden"`, or a file input with `hidden` whose
// button opens it) owes nothing (decisions § 3429).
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
	'lib/components/CoachPlanEditCard.svelte',
	'lib/components/ConfirmDialog.svelte',
	'lib/components/ConnectorLevelPicker.svelte',
	'lib/components/CourseAlerts.svelte',
	'lib/components/DateOfBirthInput.svelte',
	'lib/components/DriveCourseButton.svelte',
	'lib/components/EventEditor.svelte',
	'lib/components/FundraiserEditor.svelte',
	'lib/components/GearBackfillModal.svelte',
	'lib/components/GymEditor.svelte',
	'lib/components/GymExecutionBand.svelte',
	'lib/components/PlanBreakCard.svelte',
	'lib/components/PlanCalendarFeedCard.svelte',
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
	'lib/components/RoutineEditor.svelte',
	'lib/components/RunEditor.svelte',
	'lib/components/RunGearChips.svelte',
	'lib/components/RunPhotos.svelte',
	'lib/components/RunRaceResult.svelte',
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
	'routes/clubs/[slug]/events/[id]/board/+page.svelte',
	'routes/clubs/[slug]/+page.svelte',
	'routes/clubs/join/[token]/+page.svelte',
	'routes/coaching/athletes/[id]/+page.svelte',
	'routes/fundraisers/[id]/+page.svelte',
	'routes/gym/routines/[id]/+page.svelte',
	'routes/onboarding/+page.svelte',
	'routes/plans/[id]/+page.svelte',
	'routes/plans/library/[id]/+page.svelte',
	'routes/plans/new/+page.svelte',
	'routes/routes/[id]/+page.svelte',
	'routes/routes/[id]/roadbook/+page.svelte',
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

const CONTROLS = new Set(['input', 'select', 'textarea']);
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

function hasClass(el: El, cls: string): boolean {
	return (attr(el, 'class') ?? '').split(/\s+/).includes(cls);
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

/** True when `b` sits in a later branch of an `{#if}` that `a` is in, so
 * only one of the two is ever rendered. */
function alternatives(a: El, b: El, src: string): boolean {
	const block = /\{([#/]|:else)/g;
	const between = src.slice(a.start, b.start);
	let depth = 0;
	let floor = 0;
	let m: RegExpExecArray | null;
	while ((m = block.exec(between))) {
		if (m[1] === '#') depth++;
		else if (m[1] === '/') floor = Math.min(floor, --depth);
		else if (depth === floor) return true;
	}
	return false;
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
	const named = (group: El): boolean =>
		els.some(
			(el) =>
				el.ancestors.includes(group) &&
				hasContent(el, src, els) &&
				(group.name === 'fieldset'
					? el.name === 'legend'
					: attr(group, 'role') === 'group' && hasClass(el, GROUP_NAME))
		);
	const groupOf = (el: El): El | undefined =>
		[...el.ancestors].reverse().find((a) => a.name === 'fieldset' || attr(a, 'role') === 'group');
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
	const failures: string[] = [];
	for (const el of els) {
		if (!CONTROLS.has(el.name)) continue;
		if (attr(el, 'type') === 'hidden' || /(?:^|\s)hidden(?=[\s/]|$)/.test(el.attrs)) continue;
		if (
			el.ancestors.some(
				(a) =>
					a.name === 'label' &&
					hasContent(a, src, els) &&
					els.every(
						(c) =>
							c.start >= el.start ||
							!CONTROLS.has(c.name) ||
							!c.ancestors.includes(a) ||
							alternatives(c, el, src)
					)
			)
		) {
			continue;
		}
		const id = attr(el, 'id');
		if (id && labelFor.has(id)) continue;
		if ((attr(el, 'aria-labelledby') ?? '').split(/\s+/).some((name) => name !== '' && seenIds.has(name))) continue;
		if (
			hasCaptionRow &&
			attr(el, 'aria-label') &&
			el.ancestors.some((a) => hasClass(a, GRID_ROW))
		) {
			continue;
		}
		const group = groupOf(el);
		if (group && attr(el, 'aria-label') && named(group)) {
			const boxes = els.filter(
				(c) => CONTROLS.has(c.name) && attr(c, 'aria-label') && groupOf(c) === group
			);
			if (boxes.length >= 2) continue;
		}
		const line = source.slice(0, el.start).split('\n').length;
		failures.push(`line ${line}: <${el.name}${el.attrs.replace(/\s+/g, ' ').slice(0, 80)}>`);
	}
	return failures;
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
		unlabelledControls(
			`<div class="set-head"><span class="section-label set-cap">{t('a')}</span></div>` +
				`<div class="set-row wr"><select aria-label={t('a')}><option>1</option></select></div>`
		),
		[]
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

test('every toolbar filter awaiting the owner, and every composer, is on a registered form', () => {
	for (const file of Object.keys({ ...TOOLBAR_FILTERS_AWAITING_OWNER, ...COMPOSERS })) {
		assert.ok(FORMS.includes(file), `${file} is not in FORMS`);
	}
});

for (const file of FORMS) {
	test(`${file}: every field has a visible label`, () => {
		const source = readFileSync(join(SRC, file), 'utf8');
		assert.ok(/<(input|select|textarea)\b/.test(markup(source)), 'the form has no fields to check');
		let failures = unlabelledControls(source);
		for (const { control, why } of [...(TOOLBAR_FILTERS_AWAITING_OWNER[file] ?? []), ...(COMPOSERS[file] ?? [])]) {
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
