import { test } from 'node:test';
import assert from 'node:assert/strict';
import { JSDOM } from 'jsdom';
import {
	focusWasDropped,
	handsFocus,
	handsFocusBack,
	handsFocusOnLeave,
	handsFocusToMap,
	handsFocusToNext,
	landFocus,
	lostItsFocus,
	nearestHeading,
	resolveFocusTarget,
} from './focus_handoff.ts';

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

interface FakeBox {
	top: number;
	bottom: number;
	left: number;
	right: number;
}

const row = (top: number, left = 0): FakeBox => ({ top, bottom: top + 30, left, right: left + 200 });

function heading(tagName: string, box: FakeBox, insideControl = false) {
	return Object.assign(element(tagName), {
		getBoundingClientRect: () => box,
		closest: () => (insideControl ? {} : null),
		contains(other: unknown): boolean {
			return other === this;
		},
	});
}

test('nearestHeading: the closest heading wins, whether it is above or below', () => {
	const above = heading('H2', row(100));
	const below = heading('H2', row(460));
	assert.equal(nearestHeading(row(400), [above, below], () => true), below);
	assert.equal(nearestHeading(row(180), [above, below], () => true), above);
	assert.equal(nearestHeading(row(400), [], () => true), null);
});

test('nearestHeading: in two columns, the one in the control\'s own column wins', () => {
	const own = heading('H2', row(500));
	const other = heading('H2', row(420, 900));
	assert.equal(nearestHeading(row(400), [other, own], () => true), own);
});

test('nearestHeading: one on screen beats a closer one that is not', () => {
	const hidden = heading('H2', row(410));
	const onScreen = heading('H2', row(100));
	for (const order of [[hidden, onScreen], [onScreen, hidden]]) {
		assert.equal(nearestHeading(row(400), order, (h) => h === onScreen), onScreen);
	}
	assert.equal(nearestHeading(row(400), [onScreen, hidden], () => false), hidden);
});

test('nearestHeading: a heading with no size or inside a link is passed over', () => {
	const unrendered = heading('H2', { top: 0, bottom: 0, left: 0, right: 0 });
	const visuallyHidden = heading('H2', { top: 400, bottom: 401, left: 0, right: 1 });
	const inLink = heading('H3', row(400), true);
	const plain = heading('H2', row(900));
	assert.equal(nearestHeading(row(400), [unrendered, visuallyHidden, inLink, plain], () => true), plain);
});

test('lostItsFocus: a control that left or was disabled, never the page body', () => {
	const control = (isConnected: boolean, disabled: boolean) => ({ isConnected, matches: () => disabled });
	assert.equal(lostItsFocus(control(false, false), body), true);
	assert.equal(lostItsFocus(control(true, true), body), true);
	assert.equal(lostItsFocus(control(true, false), body), false);
	assert.equal(lostItsFocus(null, body), false);
	const bodyLike = control(true, true);
	assert.equal(lostItsFocus(bodyLike, bodyLike), false);
});

class FakeNode {
	isConnected: boolean;
	dialog: object | null = null;
	constructor(isConnected: boolean) {
		this.isConnected = isConnected;
	}
	getBoundingClientRect(): FakeBox {
		return row(400);
	}
	closest(): object | null {
		return this.dialog;
	}
}

type FakeHeading = ReturnType<typeof heading>;

/// A page as [handsFocus] reads it: its `h1`, the headings under
/// `#main-content`, and which of them are on screen.
function fakePage(headings: FakeHeading[], onScreen: FakeHeading[], h1: FakeHeading | null = null) {
	return {
		activeElement: body as unknown,
		body,
		querySelector: (selector: string) => {
			if (selector === '#main-content h1') return h1;
			return selector === '#main-content' ? { querySelectorAll: () => headings } : null;
		},
		elementFromPoint: (x: number, y: number) =>
			onScreen.find((h) => {
				const box = h.getBoundingClientRect();
				return x >= box.left && x <= box.right && y >= box.top && y <= box.bottom;
			}) ?? null,
	};
}

async function onPage(page: ReturnType<typeof fakePage>, run: () => Promise<void>) {
	const globals = globalThis as { document?: unknown };
	const before = globals.document;
	globals.document = page;
	try {
		await run();
	} finally {
		globals.document = before;
	}
}

async function retryThatEmpties(page: ReturnType<typeof fakePage>, dialog: object | null = null) {
	const globals = globalThis as { HTMLElement?: unknown };
	const before = globals.HTMLElement;
	globals.HTMLElement = FakeNode;
	const control = new FakeNode(true);
	control.dialog = dialog;
	try {
		await onPage(page, () =>
			handsFocus(() => void (control.isConnected = false), ['#gone', '#main-content h1'])({
				currentTarget: control,
			} as unknown as Event),
		);
	} finally {
		globals.HTMLElement = before;
	}
}

test('handsFocusToMap: the map that replaces the button takes the focus without scrolling', async () => {
	const { window } = new JSDOM('<div id="slot"><button>Load map</button></div>');
	const globals = globalThis as { document?: unknown; HTMLElement?: unknown };
	const before = [globals.document, globals.HTMLElement];
	globals.document = window.document;
	globals.HTMLElement = window.HTMLElement;
	try {
		const button = window.document.querySelector('button')!;
		const map = window.document.createElement('div');
		const asked: unknown[] = [];
		const focus = map.focus.bind(map);
		map.focus = (options) => {
			asked.push(options);
			focus(options);
		};
		button.focus();
		await handsFocusToMap(
			() => button.replaceWith(map),
			() => map,
		)({ currentTarget: button } as unknown as Event);
		assert.equal(window.document.activeElement, map);
		assert.equal(map.getAttribute('tabindex'), '-1');
		assert.deepEqual(asked, [{ preventScroll: true }]);
	} finally {
		[globals.document, globals.HTMLElement] = before;
	}
});

test('handsFocus: a page heading on screen takes the focus', async () => {
	const h1 = heading('H1', row(20));
	const near = heading('H2', row(420));
	await retryThatEmpties(fakePage([h1, near], [h1, near], h1));
	assert.deepEqual([h1.focused, near.focused], [1, 0]);
});

test('handsFocus: a page heading out of sight gives way to the nearest heading', async () => {
	const h1 = heading('H1', row(-1800));
	const near = heading('H2', row(420));
	await retryThatEmpties(fakePage([h1, near], [near], h1));
	assert.deepEqual([h1.focused, near.focused], [0, 1]);
	assert.equal(near.attrs.tabindex, '-1');
});

test('handsFocus: with no named target on the page, the nearest heading takes the focus', async () => {
	const near = heading('H2', row(420));
	await retryThatEmpties(fakePage([near], [near]));
	assert.equal(near.focused, 1);
});

test('handsFocus: from a dialog, only the dialog\'s own headings are candidates', async () => {
	const h1 = heading('H1', row(20));
	const behind = heading('H2', row(420));
	const inDialog = heading('H2', row(100));
	await retryThatEmpties(fakePage([h1, behind], [inDialog], h1), {
		isConnected: true,
		querySelectorAll: () => [inDialog],
	});
	assert.deepEqual([h1.focused, behind.focused, inDialog.focused], [0, 0, 1]);
});

test('handsFocus: with only the far page heading left, it still takes the focus', async () => {
	const h1 = heading('H1', row(-1800));
	await retryThatEmpties(fakePage([h1], [], h1));
	assert.equal(h1.focused, 1);
});

test('handsFocusOnLeave: focus inside a section that goes away moves on', async () => {
	const near = heading('H2', row(420));
	const page = fakePage([near], [near]);
	const held = new FakeNode(true);
	page.activeElement = held;
	await onPage(page, async () => {
		const moved = handsFocusOnLeave([null, { contains: (el: unknown) => el === held } as unknown as Element], '#gone');
		held.isConnected = false;
		page.activeElement = body;
		await moved;
	});
	assert.equal(near.focused, 1);
});

test('handsFocusOnLeave: a section that stays, or never held focus, moves nothing', async () => {
	const near = heading('H2', row(420));
	const page = fakePage([near], [near]);
	const held = new FakeNode(true);
	page.activeElement = held;
	await onPage(page, async () => {
		await handsFocusOnLeave([{ contains: () => true } as unknown as Element], '#gone');
		const elsewhere = handsFocusOnLeave([{ contains: () => false } as unknown as Element], '#gone');
		held.isConnected = false;
		page.activeElement = body;
		await elsewhere;
	});
	assert.equal(near.focused, 0);
});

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
	const globals = globalThis as { document?: unknown; HTMLElement?: unknown };
	const before = { document: globals.document, HTMLElement: globals.HTMLElement };
	globals.document = page;
	globals.HTMLElement = FakeNode;
	try {
		const handler = handsFocus(async () => {
			await options.action?.();
			control.isConnected = options.connectedAfter;
			page.activeElement = options.connectedAfter ? control : (options.activeAfter ?? body);
		}, '#heading');
		await handler({ currentTarget: control } as unknown as Event);
	} finally {
		globals.document = before.document;
		globals.HTMLElement = before.HTMLElement;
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

async function onRealPage<T>(html: string, body: (page: Document) => Promise<T>): Promise<T> {
	const { window } = new JSDOM(html, { url: 'http://localhost/list' });
	window.document.elementFromPoint = () => null;
	const names = ['document', 'location', 'HTMLElement'] as const;
	const before = names.map((name) => Object.getOwnPropertyDescriptor(globalThis, name));
	for (const name of names) Object.defineProperty(globalThis, name, { value: window[name], configurable: true });
	try {
		return await body(window.document);
	} finally {
		names.forEach((name, i) => {
			const was = before[i];
			if (was) Object.defineProperty(globalThis, name, was);
			else Reflect.deleteProperty(globalThis, name);
		});
	}
}

const LIST = '<main id="main-content"><h1>List</h1><button id="add">Add</button><ul><li><button class="x" id="a"></button></li><li><button class="x" id="b"></button></li><li><button class="x" id="c"></button></li></ul></main>';

test('handsFocusToNext: the button that took the row\'s place, then the last, then the fallback', async () => {
	await onRealPage(LIST, async (page) => {
		const press = async (id: string) => {
			const button = page.getElementById(id);
			assert.ok(button);
			let done: Promise<void> | undefined;
			button.addEventListener('click', (event) => (done = handsFocusToNext(() => button.closest('li')?.remove(), '.x', '#add')(event)));
			button.focus();
			button.click();
			await done;
			return page.activeElement?.id;
		};
		assert.equal(await press('b'), 'c');
		assert.equal(await press('c'), 'a');
		assert.equal(await press('a'), 'add');
	});
});

test('handsFocusBack: only a lost opener moves focus, and never on another page', async () => {
	await onRealPage(LIST, async (page) => {
		page.getElementById('a')?.focus();
		const back = handsFocusBack();
		page.getElementById('a')?.blur();
		back('#add');
		assert.equal(page.activeElement, page.body, 'an opener still there is not the helper\'s to focus');
		page.getElementById('a')?.closest('li')?.remove();
		page.defaultView?.history.pushState({}, '', '/elsewhere');
		back('#add');
		assert.equal(page.activeElement, page.body, 'the next page looks after its own focus');
		page.defaultView?.history.pushState({}, '', '/list');
		back('#add');
		assert.equal(page.activeElement?.id, 'add');
	});
});

test('handsFocusOnLeave: a form that closes on save hands on the field Enter was pressed in', async () => {
	await onRealPage('<main id="main-content"><form><input id="field"></form><button id="edit">Edit</button><a id="away" href="/x">x</a></main>', async (page) => {
		const save = async (held: string) => {
			page.getElementById(held)?.focus();
			const moved = handsFocusOnLeave([page.activeElement], '#edit');
			page.querySelector('form')?.remove();
			await moved;
			return page.activeElement?.id;
		};
		assert.equal(await save('field'), 'edit');
		assert.equal(await save('away'), 'away', 'focus the person moved elsewhere stays');
	});
});
