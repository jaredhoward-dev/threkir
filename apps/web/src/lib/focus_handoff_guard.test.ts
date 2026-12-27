/// A control that removes itself hands focus on (WCAG 2.4.3, decisions
/// § 3342). A Retry beside a failure, a "Clear search" or "Clear filters"
/// inside the empty state it ends: the press unmounts the button, and
/// without `handsFocus` (util/focus_handoff.ts) focus falls to the page
/// body. This reads every `<button>` under src/ that names a retry or clear
/// message, through `m` or whatever name the file imports it under (`t`,
/// `tr`), and fails one whose handler does not go through `handsFocus`.
///
/// `UNMIGRATED` counts, per file, the buttons that predate the rule and have
/// not been moved. It is not an exemption list: a count may only go down, and
/// a file that reaches zero must leave the map. A button that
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
/// (`disabled` still says what the viewer may not do), and a save, send, post or
/// sign-in button, unless its press closes the dialog or leaves the page
/// (`SAVE_LEAVES`). The last rule fails an `aria-disabled` button whose handler
/// does not refuse the second press, or whose condition it cannot read.
///
/// `STILL_DISABLING` holds every other button to the same rule, whatever its
/// label says (join, create, upload, arm, import; decisions § 3429). It passes
/// over a button that only opens something and a Cancel, which are not what
/// started the request, and counts the ones not moved yet, file by file.
///
/// A button that opens a form in its own place (Edit, Rename, Change email) is
/// removed by its press like a Retry is (decisions § 3401). `formPresses` reads the
/// markup for one, whatever its label: a press that raises a flag which hides
/// the button and shows a field, and for the Cancel or Save that closes such a
/// form with itself inside (decisions § 3413). A field is held to the `disabled` rule too: text
/// is `readonly` for a request, a checkbox or radio that starts one says
/// `aria-disabled` and cancels the click.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { basename, dirname, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parse } from 'svelte/compiler';

const SRC = resolve(dirname(fileURLToPath(import.meta.url)), '..');

function messageNames(source: string): string[] {
	return ['m', ...[...source.matchAll(/\bm as (\w+)/g)].map(([, alias]) => alias)];
}

/// A key counts by its last word, so `parks.retry` and `nutrition.searchRetry`
/// both do.
function labelEndingIn(source: string, words: string): RegExp {
	return new RegExp(`\\b(?:${messageNames(source).join('|')})\\(\\s*'[\\w.]*(?:${words})'`, 'i');
}

const SELF_REMOVING = 'retry|tryAgain|loadMap|clear(?:Search|Filters|CourseFilters|All)?';
const REMOVES_ITSELF = '(?:[\\w.]*[._])?\\w*(?:dismiss|remove|unhide|showMore|loadMore|loadEarlier)\\w*';
const OPENS_SOMETHING = /\bonclick=\{\(\) => \(\w+ = (?!null\b|false\b|\[\]|\w+\.filter\()/;
const TOGGLES =
	'\\w*(?:kudos|follow|unfollow|like|unlike|react|reaction|rsvp|imIn|imGoing|cantMakeIt|mute|archive|pin|push|notifications)(?:Name|Comment|With|Profile)?';
const SAVES = '\\w*(?:save|saving|send|sending|post|posting|submit|submitting|update|updating|sync|syncing|signIn|signingIn|signUp|signingUp)\\w*';
const ANSWERS = '\\w*(?:approve|approving|decline|reject|withdraw|apply|attach|attaching)\\w*';
const BUTTON = /<button\b[\s\S]*?<\/button\s*>/g;
const ITS_OWN_REQUEST = /busy|\w+ing\b|loading|saving|canSave|canSubmit/i;
const WORKS_IN_PLACE = 'retry|tryAgain|load(?:More|Earlier|Older)|refresh|check(?:Now|Again)';

export function unhandedButtons(source: string): string[] {
	const out: string[] = [];
	const label = labelEndingIn(source, SELF_REMOVING);
	const removes = labelEndingIn(source, REMOVES_ITSELF);
	for (const [button] of source.matchAll(BUTTON)) {
		if (!label.test(button) && (!removes.test(button) || OPENS_SOMETHING.test(button))) continue;
		if (!/\bonclick=/.test(button)) continue;
		if (/\bonclick=\{handsFocus(?:ToNext|ToMap)?\(/.test(button)) continue;
		out.push(button.replace(/\s+/g, ' ').slice(0, 140));
	}
	return out;
}

export function selfDisablingButtons(source: string): string[] {
	const label = labelEndingIn(source, WORKS_IN_PLACE);
	const toggles = labelEndingIn(source, TOGGLES);
	return [...source.matchAll(BUTTON)]
		.map(([button]) => button)
		.filter((button) => {
			const disabled = /\s(?:disabled=\{([^}]*)\}|\{(disabled)\})/.exec(button);
			if (!disabled) return false;
			return label.test(button) || (toggles.test(button) && ITS_OWN_REQUEST.test(disabled[1] ?? ''));
		})
		.map((button) => button.replace(/\s+/g, ' ').slice(0, 140));
}

/// Buttons with a save, send, post or sign-in label that set `disabled` for
/// their own request.
export function selfDisablingSaves(source: string): string[] {
	const label = labelEndingIn(source, SAVES);
	return [...source.matchAll(BUTTON)]
		.map(([button]) => button)
		.filter((button) => {
			const disabled = /\s(?:disabled=\{([^}]*)\}|\{(disabled)\})/.exec(button);
			return disabled !== null && label.test(button) && ITS_OWN_REQUEST.test(disabled[1] ?? '');
		})
		.map((button) => button.replace(/\s+/g, ' ').slice(0, 140));
}

/// The same for a button that answers a request or applies one (approve,
/// decline, withdraw, apply, attach; decisions § 3413).
export function selfDisablingAnswers(source: string): string[] {
	const label = labelEndingIn(source, ANSWERS);
	return [...source.matchAll(BUTTON)]
		.map(([button]) => button)
		.filter((button) => {
			const disabled = /\s(?:disabled=\{([^}]*)\}|\{(disabled)\})/.exec(button);
			return disabled !== null && label.test(button) && !OPENS_SOMETHING.test(button) && ITS_OWN_REQUEST.test(disabled[1] ?? '');
		})
		.map((button) => button.replace(/\s+/g, ' ').slice(0, 140));
}

const CANCELS = '\\w*cancel|\\w*keep\\w*|close';

/// Every other button that says `disabled` for its own request, whatever its
/// label, and a `ListRow` switch that does instead of `busy`.
export function otherSelfDisabling(source: string): string[] {
	const judged = [WORKS_IN_PLACE, TOGGLES, SAVES, ANSWERS, CANCELS].map((words) => labelEndingIn(source, words));
	const own = (control: string) => ITS_OWN_REQUEST.test(/\sdisabled=\{([^}]*)\}/.exec(control)?.[1] ?? '');
	const buttons = [...source.matchAll(BUTTON)]
		.map(([button]) => button)
		.filter((button) => own(button) && !OPENS_SOMETHING.test(button) && !judged.some((label) => label.test(button)));
	const rows = [...source.matchAll(/<ListRow\b[\s\S]*?\/>/g)].map(([row]) => row).filter(own);
	return [...buttons, ...rows].map((control) => control.replace(/\s+/g, ' ').slice(0, 140));
}

/// The conditions of [expression] joined by `||` outside any bracket.
function terms(expression: string): string[] {
	const out: string[] = [];
	let depth = 0;
	let from = 0;
	for (let i = 0; i < expression.length; i++) {
		if (expression[i] === '(') depth++;
		else if (expression[i] === ')') depth--;
		else if (depth === 0 && expression.startsWith('||', i)) {
			out.push(expression.slice(from, i).trim());
			from = i + 2;
		}
	}
	return [...out, expression.slice(from).trim()];
}

/// A flag without its comparison, so `busy !== null` and `busy` are one flag,
/// or null for a condition this cannot read. The owner of a field is dropped:
/// the handler may know the row by another name.
function flagName(term: string): string | null {
	const flag = /^([\w.]+)(?: !==? null| ===? [\w.']+|\.has\([\w.]+\))?$/.exec(term)?.[1];
	return flag?.replace(/^\w+(?=\.)/, '') ?? null;
}

/// Whether [body] turns the press away while [flag] is up, before it waits for
/// anything. `if (!busy) return` and `if (busy && x) return` do not; a handler
/// that is only `if (!busy) go()` does.
function refuses(body: string, flag: string): boolean {
	const start = body.split(/\bawait\b/)[0];
	const up = (condition: string) => terms(condition).some((term) => flagName(term) === flag);
	for (const [, condition] of start.matchAll(/\bif \(((?:[^()]|\((?:[^()]|\([^()]*\))*\))*)\) (?:\{\s*)?return\b/g)) {
		if (up(condition)) return true;
	}
	const only = /^onclick=\{\(\) => \{\s*if \(!([\w.]+)\) (?:void )?\w+\([^;]*\);\s*\}\}/.exec(start)?.[1];
	if (only && up(only)) return true;
	return [...start.matchAll(/[({]\s*([\w.]+(?: !== null)?) \? undefined :/g)].some(([, condition]) => up(condition));
}

/// Whether [body] turns the press away for want of [missing], a condition such
/// as `!draft.trim()`: some `if (...) return` before it waits names each input,
/// or a value the body made from it.
function refusesMissing(body: string, missing: string): boolean {
	const start = body.split(/\bawait\b/)[0];
	const checks = [...start.matchAll(/\bif \(((?:[^()]|\((?:[^()]|\([^()]*\))*\))*)\) (?:\{[^}]*)?return\b/g)].map((m) => m[1]).join(' ');
	const names = (missing.match(/!\s*[\w.]+/g) ?? []).map((n) => n.replace(/^!\s*/, '').replace(/\.(trim|length)$/, '').split('.').at(-1)!);
	return names.every((name) => {
		if (new RegExp(`^onclick=\\{\\(\\) => ${name} &&`).test(body)) return true;
		const made = [...start.matchAll(/\bconst (\w+) = ([^;]*);/g)].filter(([, , from]) => new RegExp(`\\b${name}s?\\b`).test(from)).map(([, to]) => to);
		return [name, ...made].some((n) => new RegExp(`\\b${n}\\b`).test(checks));
	});
}

/// Buttons that say `aria-disabled` while a flag is up and whose handler never
/// refuses the press for it: `disabled` used to stop the second press, and a
/// form's Enter with it. A condition the guard cannot read is reported too. One
/// that starts with `!` or a bracket says what is still missing, and the handler
/// has to refuse for that as well.
export function unrefusedPresses(source: string): string[] {
	const out: string[] = [];
	for (const { 0: button, index } of source.matchAll(BUTTON)) {
		const condition = /\baria-disabled=\{([^}]*)\}/.exec(button)?.[1];
		if (condition === undefined) continue;
		const flags = terms(condition).filter((term) => !/^[!(]/.test(term)).map(flagName);
		const missing = terms(condition).filter((term) => /^[!(]/.test(term));
		const submits = /\btype="submit"/.test(button) && !/\bonclick=/.test(button);
		const handler = submits
			? (/^onsubmit=\{(?:\(\w*\) => \{[\s\S]*?\}\}|[^\n]*)/.exec(source.slice(source.lastIndexOf('onsubmit={', index), index))?.[0] ?? '')
			: button.slice(button.indexOf('onclick={'));
		const bodies = [...new Set(handler.match(/\b[a-z]\w*/gi) ?? [])].flatMap((name) => {
			const start = source.search(new RegExp(`\\bfunction ${name}\\(`));
			return start < 0 ? [] : [source.slice(start, source.indexOf('\n\t}', start))];
		});
		if (flags.every((flag) => flag !== null && [handler, ...bodies].some((body) => refuses(body, flag))) &&
			missing.every((term) => [handler, ...bodies].some((body) => refusesMissing(body, term)))) continue;
		out.push(button.replace(/\s+/g, ' ').slice(0, 140));
	}
	return out;
}

interface Node {
	type: string;
	start: number;
	end: number;
	[key: string]: unknown;
}

function childrenOf(node: Node): Node[] {
	return Object.values(node)
		.flat()
		.filter((v): v is Node => typeof (v as Node | null)?.type === 'string');
}

function visit(node: Node, each: (node: Node, above: Node[]) => void, above: Node[] = []): void {
	each(node, above);
	for (const child of childrenOf(node)) visit(child, each, [...above, node]);
}

const FIELDS = ['input', 'textarea', 'select'];

/// Whether [source] draws a field in the page. A dialog moves focus itself.
function drawsField(source: string, fieldComponents: ReadonlySet<string>): boolean {
	if (/<Modal\b|role="dialog"/.test(source)) return false;
	return [...source.matchAll(/<(\w+)/g)].some(([, tag]) => FIELDS.includes(tag) || fieldComponents.has(tag));
}

/// `opens`: buttons that open an inline form in their own place without handing
/// it focus. The press raises a flag (`editing = true`, `editingId = m.id`, in
/// place or in the function it calls) that takes the button's branch away and
/// brings one with a field. `closes`: buttons inside such a form whose press
/// lowers the flag that shows it (Cancel, Save), without handing focus on there
/// or, through `handsFocusOnLeave`, in the function it calls.
export function formPresses(
	source: string,
	fieldComponents: ReadonlySet<string> = new Set(),
): { opens: string[]; closes: string[] } {
	const ast = parse(source, { modern: true }) as unknown as { fragment: Node; instance: { content: Node } | null };
	const text = (node: Node) => source.slice(node.start, node.end);
	const functions = new Map<string, Node>();
	if (ast.instance) {
		visit(ast.instance.content, (node) => {
			if (node.type === 'FunctionDeclaration') functions.set(text(node.id as Node), node.body as Node);
		});
	}
	const named = (node: Node) => (node.type === 'Identifier' || node.type === 'MemberExpression' ? [text(node)] : []);
	const setBy = (node: Node, up: boolean, follow = true): string[] => {
		const out: string[] = [];
		visit(node, (n) => {
			if (n.type === 'AssignmentExpression' && /^(?:null|false|undefined|''|\[\])$/.test(text(n.right as Node)) !== up) {
				out.push(...named(n.left as Node));
			}
			const called = n.type === 'Identifier' && follow ? functions.get(text(n)) : undefined;
			if (called) out.push(...setBy(called, up, false));
		});
		return out;
	};
	/// The flags [test] reads, by whether raising one makes it true.
	const flagsIn = (test: Node) => {
		const down = new Set<string>();
		const all = new Set<string>();
		visit(test, (n) => {
			for (const name of named(n)) all.add(name);
			const { operator } = n;
			if (n.type === 'UnaryExpression' && operator === '!') named(n.argument as Node).forEach((name) => down.add(name));
			if (n.type === 'BinaryExpression' && /^[!=]==$/.test(String(operator))) {
				const empty = /^(?:null|undefined|'')$/.test(text(n.right as Node));
				if ((operator === '===') === empty) named(n.left as Node).forEach((name) => down.add(name));
			}
		});
		return { up: [...all].filter((name) => !down.has(name)), down: [...down] };
	};
	const shown: { branch: Node; by: string[] }[] = [];
	const buttons: { button: Node; press: Node; hiddenBy: string[]; above: Node[] }[] = [];
	visit(ast.fragment, (node, above) => {
		if (node.type === 'IfBlock') {
			const { up, down } = flagsIn(node.test as Node);
			for (const [branch, by] of [
				[node.consequent as Node, up],
				[node.alternate as Node | null, down],
			] as const) {
				const nodes = (branch?.nodes ?? []) as Node[];
				if (branch && drawsField(nodes.map(text).join(''), fieldComponents)) shown.push({ branch, by });
			}
		}
		if (node.type !== 'Component' && !(node.type === 'RegularElement' && node.name === 'button')) return;
		const press = (node.attributes as Node[]).find((a) => a.type === 'Attribute' && a.name === 'onclick');
		if (!press) return;
		const hiddenBy = above.flatMap((block, i) => {
			if (block.type !== 'IfBlock') return [];
			const { up, down } = flagsIn(block.test as Node);
			return above[i + 1] === block.consequent ? down : up;
		});
		buttons.push({ button: node, press, hiddenBy, above });
	});
	const opens: string[] = [];
	const closes: string[] = [];
	for (const { button, press, hiddenBy, above } of buttons) {
		if (/^onclick=\{handsFocus(?:ToNext|ToMap)?\(/.test(text(press))) continue;
		const said = text(button).replace(/\s+/g, ' ').slice(0, 140);
		const raised = setBy(press, true).filter((flag) => hiddenBy.includes(flag));
		if (shown.some(({ branch, by }) => !above.includes(branch) && raised.some((flag) => by.includes(flag)))) opens.push(said);
		const handler = [...functions].filter(([name]) => new RegExp(`\\b${name}\\b`).test(text(press)));
		if (handler.some(([, body]) => text(body).includes('handsFocusOnLeave('))) continue;
		const lowered = setBy(press, false);
		if (shown.some(({ branch, by }) => above.includes(branch) && lowered.some((flag) => by.includes(flag)))) closes.push(said);
	}
	return { opens, closes };
}

/// The components that draw a field, directly or through another component.
function componentsWithFields(files: string[]): Set<string> {
	const sources = files.map((file) => [basename(file, '.svelte'), readFileSync(file, 'utf8')] as const);
	const found = new Set<string>();
	for (let size = -1; size !== found.size; ) {
		size = found.size;
		for (const [name, source] of sources) if (/^[A-Z]/.test(name) && drawsField(source, found)) found.add(name);
	}
	return found;
}

const FIELD = /<(input|textarea|select)\b(?:=>|\{(?:[^{}]|\{(?:[^{}]|\{[^{}]*\})*\})*\}|[^>{])*>/g;

/// Fields that set `disabled` for a request, and ones that say `aria-disabled`
/// without cancelling the click it does not stop.
export function selfDisablingFields(source: string): string[] {
	return [...source.matchAll(FIELD)]
		.map(([field]) => field)
		.filter((field) => {
			const disabled = /\sdisabled=\{([^}]*)\}/.exec(field)?.[1];
			if (disabled !== undefined && ITS_OWN_REQUEST.test(disabled.replace(/\bexisting\b/g, ''))) return true;
			return /\saria-disabled=/.test(field) && !/\bonclick=[\s\S]*preventDefault\(\)/.test(field);
		})
		.map((field) => field.replace(/\s+/g, ' ').slice(0, 140));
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
	'lib/components/GymSessionRunner.svelte': { count: 1, why: 'it stays in its dialog until the page is left' },
	'routes/nutrition/+page.svelte': { count: 1, why: 'taking a glass of water off leaves the button in place' },
	'routes/runs/[id]/+page.svelte': { count: 1, why: 'it reloads the whole page' },
	'routes/settings/account/waiting/+page.svelte': { count: 1, why: 'its handler moves focus to the list it loaded' },
};

/// Buttons that still use `disabled` while they work, per file. As with
/// `UNMIGRATED`, a count may only go down.
const SELF_DISABLING: Record<string, number> = {
};

const CLOSES_DIALOG = 'it closes its dialog';
const CALLER_CLOSES = 'the caller closes the editor or opens what was saved';
const LEAVES_PAGE = 'it leaves the page';
const ATTACH_OPENS_PICKER = 'it opens the file picker, and Send starts the request it waits for';

/// Save and send buttons where `disabled` costs nothing on success, because
/// the press ends the surface the button is on. A save that fails leaves the
/// dialog open with focus lost, so an entry here is still one to move.
const SAVE_LEAVES: Record<string, { count: number; why: string }> = {
	'lib/components/FoodEntryEditor.svelte': { count: 1, why: CLOSES_DIALOG },
	'lib/components/MealPlanEditor.svelte': { count: 1, why: CALLER_CLOSES },
	'lib/components/PlatePhotoLogger.svelte': { count: 1, why: CALLER_CLOSES },
	'lib/components/RunGearChips.svelte': { count: 1, why: CLOSES_DIALOG },
	'lib/components/SessionRunner.svelte': { count: 1, why: 'the runner ends' },
	'routes/dashboard/DashboardView.svelte': { count: 1, why: CLOSES_DIALOG },
	'routes/gym/session/[routineId]/+page.svelte': { count: 1, why: LEAVES_PAGE },
	'routes/routes/new/+page.svelte': { count: 1, why: 'it waits for a route to be drawn, then opens the save dialog' },
};

/// Save and send buttons not judged yet. A count may only go down.
const SAVES_DISABLING: Record<string, number> = {};

const UNMIGRATED: Record<string, number> = {};

/// Buttons `otherSelfDisabling` finds that are not moved yet. A count may only
/// go down, and a file that is not here may not gain one.
const STILL_DISABLING: Record<string, number> = {
	'lib/components/ExerciseCataloguePicker.svelte': 1,
	'lib/components/FoodLogEditor.svelte': 2,
	'lib/components/GymSessionRunner.svelte': 2,
	'routes/coaching/+page.svelte': 1,
	'routes/gym/[id]/+page.svelte': 1,
	'routes/gym/routines/[id]/+page.svelte': 2,
	'routes/gym/routines/library/[id]/+page.svelte': 1,
	'routes/plans/library/[id]/+page.svelte': 1,
	'routes/sessions/[id]/+page.svelte': 2,
};

const OTHER_STARTS_IT = 'another control starts the request, so focus is there';
const OPENS_CHECK = 'it checks, then opens a dialog, which takes focus';

/// Buttons that are `disabled` during a request they did not start, or whose
/// press leaves the page.
const NOT_ITS_REQUEST: Record<string, { count: number; why: string }> = {
	'lib/components/CaptionEditForm.svelte': { count: 1, why: 'it is the Cancel, labelled by its caller' },
	'lib/components/GearBackfillModal.svelte': { count: 1, why: OTHER_STARTS_IT },
	'lib/components/PeriodSummary.svelte': { count: 1, why: 'it waits for the page to read' },
	'lib/components/PlanBreakCard.svelte': { count: 2, why: 'they open the proposal; its Apply starts the request' },
	'lib/components/PlatePhotoLogger.svelte': { count: 1, why: OTHER_STARTS_IT },
	'lib/components/RaceCourseTools.svelte': { count: 1, why: 'its dialog closes on the press, before the undo window' },
	'lib/components/RunPlanWorkoutPrompt.svelte': { count: 1, why: OTHER_STARTS_IT },
	'lib/components/RunShareImageDialog.svelte': { count: 7, why: OTHER_STARTS_IT },
	'routes/clubs/[slug]/events/[id]/board/+page.svelte': { count: 2, why: OTHER_STARTS_IT },
	'routes/login/+page.svelte': { count: 2, why: LEAVES_PAGE },
	'routes/oauth/consent/+page.svelte': { count: 2, why: LEAVES_PAGE },
	'routes/plans/[id]/+page.svelte': { count: 11, why: OPENS_CHECK },
	'routes/routes/[id]/+page.svelte': { count: 1, why: 'it waits for the marker editor to close' },
	'routes/routes/new/+page.svelte': { count: 3, why: OTHER_STARTS_IT },
	'routes/settings/account/deleted/+page.svelte': { count: 1, why: 'its handler moves focus once the row is back' },
};

/// Openers not moved yet. A count may only go down.
const OPENERS: Record<string, number> = {};

const OPENER_MOVES_FOCUS: Record<string, { count: number; why: string }> = {
	'lib/components/FoodLogEditor.svelte': { count: 1, why: 'picking a food focuses its portion field once the food is read' },
};

/// Buttons that close the form they are in and drop focus, not moved yet. A
/// count may only go down.
const CLOSERS: Record<string, number> = {};

const CLOSER_MOVES_FOCUS: Record<string, { count: number; why: string }> = {
	'lib/components/FoodLogEditor.svelte': { count: 2, why: 'unpick puts focus back on the food that was picked' },
	'routes/settings/devices/+page.svelte': { count: 2, why: 'the form is in a dialog, which hands focus back' },
};

/// Approve, decline, apply and attach buttons that disable themselves, not
/// moved yet. A count may only go down.
const ANSWERS_DISABLING: Record<string, number> = {};
const ANSWER_LEAVES: Record<string, { count: number; why: string }> = {
	'routes/messages/[[id]]/+page.svelte': { count: 1, why: ATTACH_OPENS_PICKER },
	'routes/messages/group/[id]/+page.svelte': { count: 1, why: ATTACH_OPENS_PICKER },
	'routes/oauth/consent/+page.svelte': { count: 1, why: LEAVES_PAGE },
	'routes/plans/[id]/+page.svelte': { count: 1, why: CLOSES_DIALOG },
};

/// Fields not moved yet. A count may only go down.
const FIELDS_DISABLING: Record<string, number> = {};

const BUTTON_STARTS_IT = 'a button starts the request, so focus is on the button';

/// Checkboxes, radios and selects, which have no `readonly`, beside a button
/// that starts the request.
const FIELD_NEVER_HOLDS: Record<string, { count: number; why: string }> = {
	'lib/components/CoachPlanEditCard.svelte': { count: 2, why: BUTTON_STARTS_IT },
	'lib/components/GearBackfillModal.svelte': { count: 2, why: BUTTON_STARTS_IT },
	'lib/components/PlanChangeRequestCard.svelte': { count: 2, why: BUTTON_STARTS_IT },
	'lib/components/RunShareImageDialog.svelte': { count: 1, why: BUTTON_STARTS_IT },
	'routes/coaching/athletes/[id]/+page.svelte': { count: 1, why: BUTTON_STARTS_IT },
	'routes/settings/integrations/+page.svelte': { count: 1, why: BUTTON_STARTS_IT },
	'routes/clubs/[slug]/events/[id]/+page.svelte': { count: 1, why: 'the file input is hidden; the button beside it opens it' },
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

test('unrefusedPresses: a negated or partial check, a field, a prop and an unreadable condition', () => {
	const page = (guard: string, condition: string, onclick = 'go') =>
		`<script>\n\tasync function go(row) {\n\t\t${guard}\n\t\tawait save();\n\t}\n</script>\n<button onclick={${onclick}} aria-disabled={${condition}}>x</button>`;
	const refused = (...args: Parameters<typeof page>) => unrefusedPresses(page(...args)).length === 0;
	assert.ok(refused('if (respondingId) return;', 'respondingId !== null'));
	assert.ok(!refused('if (!respondingId) return;', 'respondingId !== null'));
	assert.ok(!refused('if (busy && other) return;', 'busy'));
	assert.ok(refused('if (row.loading) return;', 'integration.loading'));
	assert.ok(!refused('', 'integration.loading'));
	assert.ok(refused('if (rows.has(row.id)) return;', 'rows.has(r.id)'));
	assert.ok(!refused('', 'busy', '() => onfollow(plan)'));
	assert.ok(refused('', 'busy', '() => (busy ? undefined : onfollow(plan))'));
	assert.ok(refused('', 'added', '() => { if (!added) void go(row); }'));
	assert.ok(!refused('await load();\n\t\tif (busy) return;', 'busy'));
	assert.ok(!refused('if (busy) return;', 'busy ? true : late'));
	assert.ok(!refused('if (busy) return;', 'busy || !draft.trim()'));
	assert.ok(refused('if (busy || !draft.trim()) return;', 'busy || !draft.trim()'));
	assert.ok(refused('const text = draft.trim();\n\t\tif (busy || !text) return;', 'busy || !draft.trim()'));
	assert.ok(!refused('if (busy) return;', 'busy || (club.requires_waiver && !waiverAck)'));
});

test('selfDisablingSaves: a save, send or sign-in button is held to its own request only', () => {
	const button = (key: string, attrs: string) => `<button onclick={go} ${attrs}>{m('${key}')}</button>`;
	for (const key of ['messages.send', 'settingsAccount.handleSave', 'runSocial.posting', 'login.signIn']) {
		assert.equal(selfDisablingSaves(button(key, 'disabled={busy || !draft.trim()}')).length, 1, key);
		assert.deepEqual(selfDisablingSaves(button(key, 'disabled={!draft.trim()} aria-disabled={busy}')), [], key);
	}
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

test('a save or send button keeps focus while it works, unless its press leaves', () => {
	const found: Record<string, string[]> = {};
	for (const file of svelteFiles(SRC)) {
		const hits = selfDisablingSaves(readFileSync(file, 'utf8'));
		if (hits.length > 0) found[relative(SRC, file)] = hits;
	}
	for (const [file, { count, why }] of Object.entries(SAVE_LEAVES)) {
		assert.ok(count > 0 && why.length > 0, `${file}: SAVE_LEAVES needs a count and a reason`);
	}
	assert.deepEqual(
		countProblems(
			found,
			SAVES_DISABLING,
			SAVE_LEAVES,
			'save/send button(s) that disable themselves',
			'Use aria-disabled={busy} and return early from the handler while busy, or count it in SAVE_LEAVES with a reason.',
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

test('formPresses: a button that puts a form in its own place is found, by its flag or its handler', () => {
	const form = '<form><input /></form>';
	const script = '<script>\n\tfunction start(row) {\n\t\teditingId = row.id;\n\t}\n</script>\n';
	for (const page of [
		`{#if editing}${form}{:else}<button onclick={() => (editing = true)}>Edit</button>{/if}`,
		`{#if !editing}<button onclick={() => { error = null; editing = true; }}>Edit</button>{/if}{#if editing}${form}{/if}`,
		`{#if editingId === m.id}${form}{/if}{#if m.mine && editingId !== m.id}<button onclick={() => start(m)}>Edit</button>{/if}`,
		`{#if editingId === null}<button onclick={() => start(m)}>Edit</button>{:else}${form}{/if}`,
		`{#if editing}<NameForm />{:else}<IconButton onclick={() => (editing = true)} />{/if}`,
	]) {
		assert.equal(formPresses(script + page, new Set(['NameForm'])).opens.length, 1, page);
	}
});

test('formPresses: handsFocus, a button that stays, a closing press or a branch with no field passes', () => {
	const form = '<form><input /></form>';
	for (const page of [
		`{#if editing}${form}{:else}<button onclick={handsFocus(() => (editing = true), 'input')}>Edit</button>{/if}`,
		`<button onclick={() => (editing = true)}>Edit</button>{#if editing}${form}{/if}`,
		`{#if editing}${form}<button onclick={() => (editing = false)}>Cancel</button>{/if}`,
		`{#if open}<p>Text</p>{:else}<button onclick={() => (open = true)}>More</button>{/if}`,
		`{#if open}<Modal>${form}</Modal>{:else}<button onclick={() => (open = true)}>Edit</button>{/if}`,
		`{#if loading}<p>Wait</p>{:else if failed}<button onclick={() => (loading = true)}>Go</button>{:else}${form}{/if}`,
	]) {
		assert.deepEqual(formPresses(page).opens, [], page);
	}
});

test('selfDisablingFields: disabled for a request is found, readonly or a cancelled click is not', () => {
	assert.equal(selfDisablingFields('<textarea bind:value={x} disabled={busy}></textarea>').length, 1);
	assert.equal(selfDisablingFields('<input type="checkbox" onchange={(e) => go(e)} disabled={savingId !== null} />').length, 1);
	assert.equal(selfDisablingFields('<input type="checkbox" aria-disabled={busy} />').length, 1);
	assert.deepEqual(selfDisablingFields('<textarea bind:value={x} readonly={busy}></textarea>'), []);
	assert.deepEqual(selfDisablingFields('<input disabled={!healthDataConsent} />'), []);
	assert.deepEqual(selfDisablingFields('<select disabled={!!existing}>'), []);
	assert.deepEqual(
		selfDisablingFields('<input type="checkbox" aria-disabled={busy} onclick={(e) => { if (busy) e.preventDefault(); }} />'),
		[],
	);
});

test('formPresses: a press that closes the form it is in is found, unless it hands focus on', () => {
	const script =
		'<script>\n\tfunction save() {\n\t\teditingId = null;\n\t}\n\tfunction handed() {\n\t\tvoid handsFocusOnLeave([el], x);\n\t\teditingId = null;\n\t}\n</script>\n';
	const form = (press: string) => `${script}{#if editingId === m.id}<textarea></textarea><button onclick={${press}}>x</button>{/if}`;
	const closes = (page: string) => formPresses(page).closes.length;
	assert.equal(closes(form('save')), 1);
	assert.equal(closes(form('() => (editingId = null)')), 1);
	assert.equal(closes(form("handsFocus(save, '#edit')")), 0);
	assert.equal(closes(form('handed')), 0);
	assert.equal(closes(form('() => (other = null)')), 0);
	assert.equal(closes('{#if open}<p>Text</p><button onclick={() => (open = false)}>x</button>{/if}'), 0);
});

test('selfDisablingAnswers: an approve or attach button is held to its own request only', () => {
	const button = (key: string, attrs: string, press = 'go') => `<button onclick={${press}} ${attrs}>{m('${key}')}</button>`;
	for (const key of ['planChange.approveSelected', 'planChange.decline', 'planChange.applyMyself', 'settingsGear.backfillAttach']) {
		assert.equal(selfDisablingAnswers(button(key, 'disabled={busy || kept === 0}')).length, 1, key);
		assert.deepEqual(selfDisablingAnswers(button(key, 'disabled={kept === 0} aria-disabled={busy}')), [], key);
	}
	assert.deepEqual(selfDisablingAnswers(button('a.withdraw', 'disabled={busy}', '() => (asking = true)')), []);
});

test('otherSelfDisabling: any label is held to its own request, an opener, a Cancel and a judged label are not', () => {
	const button = (key: string, attrs: string, press = 'go') => `<button onclick={${press}} ${attrs}>{m('${key}')}</button>`;
	for (const key of ['eventDetail.armRace', 'clubHome.joinClub', 'segments.create', 'photos.upload']) {
		assert.equal(otherSelfDisabling(button(key, 'disabled={busy}')).length, 1, key);
		assert.deepEqual(otherSelfDisabling(button(key, 'aria-disabled={busy}')), [], key);
		assert.deepEqual(otherSelfDisabling(button(key, 'disabled={!name.trim()} aria-disabled={busy}')), [], key);
	}
	assert.deepEqual(otherSelfDisabling(button('x.leave', 'disabled={busy}', '() => (confirmLeave = true)')), []);
	assert.deepEqual(otherSelfDisabling(button('common.cancel', 'disabled={busy}')), []);
	assert.deepEqual(otherSelfDisabling(button('common.save', 'disabled={busy}')), []);
	assert.equal(otherSelfDisabling('<ListRow kind="toggle" title={t} disabled={saving} onchange={(v) => save(v)} />').length, 1);
	assert.deepEqual(otherSelfDisabling('<ListRow kind="toggle" title={t} busy={saving} disabled={!consent} />'), []);
});

test('a button that starts a request keeps focus while it runs, whatever its label', () => {
	const found: Record<string, string[]> = {};
	for (const file of svelteFiles(SRC)) {
		const hits = otherSelfDisabling(readFileSync(file, 'utf8'));
		if (hits.length > 0) found[relative(SRC, file)] = hits;
	}
	for (const [file, { count, why }] of Object.entries(NOT_ITS_REQUEST)) {
		assert.ok(count > 0 && why.length > 0, `${file}: NOT_ITS_REQUEST needs a count and a reason`);
	}
	assert.deepEqual(
		countProblems(
			found,
			STILL_DISABLING,
			NOT_ITS_REQUEST,
			'button(s) that disable themselves for their own request',
			'Use aria-disabled={busy} and return early from the handler while busy (on a ListRow, busy={busy}).',
		),
		[],
	);
});

test('unhandedButtons: Load map hands focus to the map', () => {
	assert.equal(unhandedButtons(`<button onclick={loadMapNow}>{m('runMap.loadMap')}</button>`).length, 1);
	assert.deepEqual(unhandedButtons(`<button onclick={handsFocusToMap(loadMapNow, () => mapEl)}>{m('live.loadMap')}</button>`), []);
});

test('a button that closes the form it is in hands focus on', () => {
	const files = svelteFiles(SRC);
	const fieldComponents = componentsWithFields(files);
	const found: Record<string, string[]> = {};
	for (const file of files) {
		const hits = formPresses(readFileSync(file, 'utf8'), fieldComponents).closes;
		if (hits.length > 0) found[relative(SRC, file)] = hits;
	}
	assert.deepEqual(
		countProblems(found, CLOSERS, CLOSER_MOVES_FOCUS, 'button(s) that close their form and drop focus', 'Wrap the handler: onclick={handsFocus(close, opener)}.'),
		[],
	);
});

test('an approve, decline, apply or attach button keeps focus while it works, unless its press leaves', () => {
	const found: Record<string, string[]> = {};
	for (const file of svelteFiles(SRC)) {
		const hits = selfDisablingAnswers(readFileSync(file, 'utf8'));
		if (hits.length > 0) found[relative(SRC, file)] = hits;
	}
	assert.deepEqual(
		countProblems(
			found,
			ANSWERS_DISABLING,
			ANSWER_LEAVES,
			'approve/apply button(s) that disable themselves',
			'Use aria-disabled={busy} and return early from the handler while busy.',
		),
		[],
	);
});

test('a button that opens a form in its own place hands focus to it', () => {
	const files = svelteFiles(SRC);
	const fieldComponents = componentsWithFields(files);
	assert.ok(fieldComponents.has('GroupPeoplePicker') && !fieldComponents.has('GroupCreateDialog'));
	const found: Record<string, string[]> = {};
	for (const file of files) {
		const hits = formPresses(readFileSync(file, 'utf8'), fieldComponents).opens;
		if (hits.length > 0) found[relative(SRC, file)] = hits;
	}
	assert.deepEqual(
		countProblems(found, OPENERS, OPENER_MOVES_FOCUS, 'button(s) that open a form and drop focus', 'Wrap the handler: onclick={handsFocus(open, field)}.'),
		[],
	);
});

test('a field keeps focus while a request runs', () => {
	const found: Record<string, string[]> = {};
	for (const file of svelteFiles(SRC)) {
		const hits = selfDisablingFields(readFileSync(file, 'utf8'));
		if (hits.length > 0) found[relative(SRC, file)] = hits;
	}
	assert.deepEqual(
		countProblems(
			found,
			FIELDS_DISABLING,
			FIELD_NEVER_HOLDS,
			'field(s) that disable themselves for a request',
			'Use readonly on a text field; on a checkbox or radio, aria-disabled and an onclick that calls preventDefault().',
		),
		[],
	);
});
