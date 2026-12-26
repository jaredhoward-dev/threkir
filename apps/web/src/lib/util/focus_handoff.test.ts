import { test } from 'node:test';
import assert from 'node:assert/strict';
import { focusWasDropped, handsFocus, landFocus, resolveFocusTarget } from './focus_handoff.ts';

const body = { tagName: 'BODY' } as unknown as HTMLElement;
const doc = (activeElement: unknown) => ({ activeElement, body }) as Pick<Document, 'activeElement' | 'body'>;

function element(tagName: string, attrs: Record<string, string> = {}) {
	const set = { ...attrs };
	let focused = 0;
	return {
		tagName,
		hasAttribute: (name: string) => name in set,
		setAttribute: (name: string, value: string) => void (set[name] = value),
		focus: () => void focused++,
		attrs: set,
		get focused() {
			return focused;
		},
	};
}

test('focusWasDropped: a removed control with focus on the body dropped it', () => {
	assert.equal(focusWasDropped({ isConnected: false }, doc(body)), true);
	assert.equal(focusWasDropped({ isConnected: false }, doc(null)), true);
	assert.equal(focusWasDropped(null, doc(body)), true);
});

test('focusWasDropped: a control still on the page keeps focus, even unfocused', () => {
	assert.equal(focusWasDropped({ isConnected: true }, doc(body)), false);
});

test('focusWasDropped: focus the person moved elsewhere is left alone', () => {
	assert.equal(focusWasDropped({ isConnected: false }, doc(element('A', { href: '/' }))), false);
});

test('landFocus: a heading takes tabindex -1 and the focus', () => {
	const heading = element('H2');
	assert.equal(landFocus({ isConnected: false }, heading, doc(body)), true);
	assert.equal(heading.attrs.tabindex, '-1');
	assert.equal(heading.focused, 1);
});

test('landFocus: a field or button is focused without a tabindex', () => {
	for (const tag of ['INPUT', 'BUTTON']) {
		const target = element(tag);
		assert.equal(landFocus({ isConnected: false }, target, doc(body)), true);
		assert.equal('tabindex' in target.attrs, false);
		assert.equal(target.focused, 1);
	}
});

test('landFocus: nothing moves while the control is on the page, focus is elsewhere, or no target exists', () => {
	const heading = element('H2');
	assert.equal(landFocus({ isConnected: true }, heading, doc(body)), false);
	assert.equal(landFocus({ isConnected: false }, heading, doc(element('INPUT'))), false);
	assert.equal(landFocus({ isConnected: false }, null, doc(body)), false);
	assert.equal(heading.focused, 0);
	assert.equal('tabindex' in heading.attrs, false);
});

test('resolveFocusTarget: the first selector on the page wins, in the order given', () => {
	const page: Record<string, object> = { '#heading': { id: 'heading' }, '#retry': { id: 'retry' } };
	const root = { querySelector: (selector: string) => page[selector] ?? null } as unknown as ParentNode;
	assert.deepEqual(resolveFocusTarget(['#retry', '#heading'], root), { id: 'retry' });
	assert.deepEqual(resolveFocusTarget(['#gone', '#heading'], root), { id: 'heading' });
	assert.deepEqual(resolveFocusTarget('#heading', root), { id: 'heading' });
	assert.equal(resolveFocusTarget(['#gone'], root), null);
	assert.equal(resolveFocusTarget(undefined, root), null);
});

test('resolveFocusTarget: a function answers for itself', () => {
	const el = { id: 'x' } as unknown as HTMLElement;
	const root = { querySelector: () => null } as unknown as ParentNode;
	assert.equal(resolveFocusTarget(() => el, root), el);
	assert.equal(resolveFocusTarget(() => undefined, root), null);
});

class FakeNode {
	isConnected: boolean;
	constructor(isConnected: boolean) {
		this.isConnected = isConnected;
	}
}

async function press(options: {
	connectedAfter: boolean;
	activeAfter?: unknown;
	action?: () => unknown;
}) {
	const heading = element('H2');
	const control = new FakeNode(true);
	const page = {
		activeElement: control as unknown,
		body,
		querySelector: (selector: string) => (selector === '#heading' ? heading : null),
	};
	const globals = globalThis as { document?: unknown; Node?: unknown };
	const before = { document: globals.document, Node: globals.Node };
	globals.document = page;
	globals.Node = FakeNode;
	try {
		const handler = handsFocus(async () => {
			await options.action?.();
			control.isConnected = options.connectedAfter;
			page.activeElement = options.connectedAfter ? control : (options.activeAfter ?? body);
		}, '#heading');
		await handler({ currentTarget: control } as unknown as Event);
	} finally {
		globals.document = before.document;
		globals.Node = before.Node;
	}
	return heading;
}

test('handsFocus: a control its own press removed hands focus to the target', async () => {
	const heading = await press({ connectedAfter: false });
	assert.equal(heading.focused, 1);
	assert.equal(heading.attrs.tabindex, '-1');
});

test('handsFocus: a control still on the page keeps the focus', async () => {
	const heading = await press({ connectedAfter: true });
	assert.equal(heading.focused, 0);
	assert.equal('tabindex' in heading.attrs, false);
});

test('handsFocus: focus the person moved elsewhere during the action is left alone', async () => {
	const heading = await press({ connectedAfter: false, activeAfter: element('INPUT') });
	assert.equal(heading.focused, 0);
});

test('handsFocus: a rejected action still propagates', async () => {
	const failure = new Error('load failed');
	await assert.rejects(
		press({
			connectedAfter: true,
			action: () => Promise.reject(failure),
		}),
		(thrown) => thrown === failure,
	);
});
