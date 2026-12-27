import { tick } from 'svelte';
import { isNativelyFocusable } from '../settings/setting_focus.ts';

// Where focus goes when the control that was pressed removes itself (WCAG
// 2.4.3, decisions § 3342). A Retry that brings the list back, a "Clear
// search" inside the empty state it ends, a filter chip that undoes itself:
// each is unmounted by its own press, and the browser then drops focus to
// the page body, so the next Tab starts from the top of the page and a
// screen reader is told nothing. `handsFocus` wraps the handler and, once
// the press has run, lands focus on what it revealed (a heading, a list) or
// on the field it emptied. `focus_handoff_guard.test.ts` fails a
// self-removing control that does not go through it.
//
// Landing must not throw the page to its top (decisions § 3360). A component
// that shows nothing after a retry has only the page's `h1` left to name, and
// focusing that far up scrolls everyone there. So when the target is an `h1`
// out of sight, or there is none, focus lands on the heading nearest to where
// the control was. The focus call still scrolls when nothing nearer is on
// screen, so keyboard focus is never left out of view.

/// What takes the focus: a selector, selectors in order of preference (the
/// first one on the page wins, so a Retry can name the content and then the
/// error it may show again), or a function returning the element.
export type FocusTarget = string | readonly string[] | (() => HTMLElement | null | undefined);

type FocusDocument = Pick<Document, 'activeElement' | 'body'>;

/// Whether the press left focus nowhere: the control is off the page and
/// nothing else holds focus. A control still on the page keeps it, and a
/// person who has moved on while a load ran is left where they went.
export function focusWasDropped(control: Pick<Node, 'isConnected'> | null, doc: FocusDocument): boolean {
	if (control?.isConnected) return false;
	return doc.activeElement === null || doc.activeElement === doc.body;
}

export function resolveFocusTarget(
	target: FocusTarget | undefined,
	root: Pick<ParentNode, 'querySelector'>,
): HTMLElement | null {
	if (target === undefined) return null;
	if (typeof target === 'function') return target() ?? null;
	for (const selector of typeof target === 'string' ? [target] : target) {
		const found = root.querySelector<HTMLElement>(selector);
		if (found) return found;
	}
	return null;
}

/// Focus [target] when [control] dropped it. A heading or a list takes
/// `tabindex="-1"` so it can hold focus without joining the tab order.
/// Returns whether focus moved.
export function landFocus(
	control: Pick<Node, 'isConnected'> | null,
	target: Pick<HTMLElement, 'tagName' | 'hasAttribute' | 'setAttribute' | 'focus'> | null,
	doc: FocusDocument,
	options?: FocusOptions,
): boolean {
	if (!target || !focusWasDropped(control, doc)) return false;
	if (!isNativelyFocusable(target)) target.setAttribute('tabindex', '-1');
	target.focus(options);
	return true;
}

type Box = Pick<DOMRect, 'top' | 'bottom' | 'left' | 'right'>;

function gap(point: number, start: number, end: number): number {
	return Math.max(start - point, 0, point - end);
}

/// The heading closest to the middle of [from], one that is [seen] before any
/// that is not. A heading inside a link or button names that control, and one
/// with no size (a visually hidden one is 1px) is no landmark for the eye.
export function nearestHeading<T extends { getBoundingClientRect(): Box; closest(selector: string): unknown }>(
	from: Box,
	headings: Iterable<T>,
	seen: (heading: T) => boolean,
): T | null {
	const x = (from.left + from.right) / 2;
	const y = (from.top + from.bottom) / 2;
	let best: { heading: T; seen: boolean; distance: number } | null = null;
	for (const heading of headings) {
		const box = heading.getBoundingClientRect();
		if (box.right - box.left <= 1 || box.bottom - box.top <= 1) continue;
		if (heading.closest('a, button')) continue;
		const next = {
			heading,
			seen: seen(heading),
			distance: Math.hypot(gap(x, box.left, box.right), gap(y, box.top, box.bottom)),
		};
		if (!best || (next.seen === best.seen ? next.distance < best.distance : next.seen)) best = next;
	}
	return best?.heading ?? null;
}

/// Whether the middle of [el] is on screen and not covered (by a sticky bar,
/// a dialog's backdrop, or the edge of a scrolling panel).
function isSeen(el: HTMLElement): boolean {
	const box = el.getBoundingClientRect();
	const hit = document.elementFromPoint((box.left + box.right) / 2, (box.top + box.bottom) / 2);
	return hit !== null && el.contains(hit);
}

interface Place {
	control: HTMLElement | null;
	from: Box | null;
	dialog: Element | null;
}

/// Where [control] stands, read before it goes.
function placeOf(control: HTMLElement | null): Place {
	return {
		control,
		from: control?.getBoundingClientRect() ?? null,
		dialog: control?.closest('[role="dialog"]') ?? null,
	};
}

function landFrom(place: Place, target: FocusTarget, options?: FocusOptions): void {
	if (!focusWasDropped(place.control, document)) return;
	const named = resolveFocusTarget(target, document);
	const stays = named && (named.tagName !== 'H1' || isSeen(named));
	const root = place.dialog?.isConnected
		? place.dialog
		: (document.querySelector('[aria-modal="true"]') ?? document.querySelector('#main-content'));
	const near =
		stays || !place.from || !root
			? null
			: nearestHeading(place.from, root.querySelectorAll<HTMLElement>('h1, h2, h3, h4, h5, h6'), isSeen);
	landFocus(place.control, near ?? named, document, options);
}

/// Hands focus on when a section goes away by itself while it holds focus (a
/// note that a later reload ends, a prompt its dialog's answer ends), with no
/// press to wrap. Call it from an `$effect.pre` that reads what the section is
/// drawn from: focus is read before the DOM update and moved after it.
export async function handsFocusOnLeave(
	sections: readonly (Element | null | undefined)[],
	target: FocusTarget,
): Promise<void> {
	const held = document.activeElement;
	if (!held || !sections.some((section) => section?.contains(held))) return;
	const place = placeOf(held as HTMLElement);
	await tick();
	landFrom(place, target);
}

/// Whether [control], which had focus, can no longer keep it: it left the
/// page, or its own press disabled it. The body is not a control.
export function lostItsFocus(
	control: { isConnected: boolean; matches(selector: string): boolean } | null,
	body: unknown,
): boolean {
	if (!control || control === body) return false;
	return !control.isConnected || control.matches(':disabled');
}

/// For a dialog, called as it opens: remembers what had focus, and returns the
/// hand-off to call once the dialog has gone or its action has finished. It
/// moves focus only when the opener can no longer hold it and nothing else
/// does, and not after a move to another page, whose focus is not ours.
export function handsFocusBack(): (target?: FocusTarget) => void {
	const place = placeOf(document.activeElement as HTMLElement | null);
	const path = location.pathname;
	return (target = '#main-content h1') => {
		if (location.pathname !== path || !lostItsFocus(place.control, document.body)) return;
		landFrom({ ...place, control: null }, target);
	};
}

/// A press handler that runs [action] (awaiting it when it is async, so a
/// Retry lands on what the load brought), lets the page re-render, then
/// hands focus to [target] if the pressed control went away: with none named,
/// the page's heading, or the one nearest the control when that is out of sight.
export function handsFocus(
	action: () => unknown,
	target: FocusTarget = '#main-content h1',
	options?: FocusOptions,
): (event: Event) => Promise<void> {
	return async (event) => {
		const place = placeOf(event.currentTarget instanceof HTMLElement ? event.currentTarget : null);
		try {
			await action();
		} finally {
			await tick();
			landFrom(place, target, options);
		}
	};
}

/// `handsFocus` for "Load map": focus goes to the map that takes the button's
/// place, without scrolling. The map stands where the button was pressed, and
/// one taller than the window would otherwise move the page (decisions § 3413).
export function handsFocusToMap(load: () => unknown, map: FocusTarget): (event: Event) => Promise<void> {
	return handsFocus(load, map, { preventScroll: true });
}

/// `handsFocus` for a button that removes its own row (or chip) from a list
/// where each has one, all matching [buttons]: focus goes to the button that
/// took its place, the last one when it was last, and to [emptied] when none
/// is left.
export function handsFocusToNext(
	action: () => unknown,
	buttons: string,
	emptied: FocusTarget = '#main-content h1',
): (event: Event) => Promise<void> {
	return (event) => {
		const at = [...document.querySelectorAll(buttons)].indexOf(event.currentTarget as Element);
		return handsFocus(action, () => {
			const left = document.querySelectorAll<HTMLElement>(buttons);
			return left[Math.min(at, left.length - 1)] ?? resolveFocusTarget(emptied, document);
		})(event);
	};
}
