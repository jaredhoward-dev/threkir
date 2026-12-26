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
): boolean {
	if (!target || !focusWasDropped(control, doc)) return false;
	if (!isNativelyFocusable(target)) target.setAttribute('tabindex', '-1');
	target.focus();
	return true;
}

/// A press handler that runs [action] (awaiting it when it is async, so a
/// Retry lands on what the load brought), lets the page re-render, then
/// hands focus to [target] if the pressed control went away.
export function handsFocus(action: () => unknown, target: FocusTarget): (event: Event) => Promise<void> {
	return async (event) => {
		const control = event.currentTarget instanceof Node ? event.currentTarget : null;
		try {
			await action();
		} finally {
			await tick();
			landFocus(control, resolveFocusTarget(target, document), document);
		}
	};
}
