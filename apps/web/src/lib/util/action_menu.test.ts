import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fitsAsButtons, menuOrder, selectItem, type ActionMenuItem } from './action_menu.ts';

const item = (id: string, destructive = false): ActionMenuItem => ({
	id,
	label: id,
	icon: 'add',
	destructive,
});

test('one or two plain actions are labelled buttons', () => {
	assert.equal(fitsAsButtons([item('a')]), true);
	assert.equal(fitsAsButtons([item('a'), item('b')]), true);
});

test('none, three, or any destructive action make a menu', () => {
	assert.equal(fitsAsButtons([]), false);
	assert.equal(fitsAsButtons([item('a'), item('b'), item('c')]), false);
	assert.equal(fitsAsButtons([item('delete', true)]), false);
	assert.equal(fitsAsButtons([item('a'), item('delete', true)]), false);
});

test('a menu puts destructive actions last, in the order given otherwise', () => {
	const ordered = menuOrder([item('delete', true), item('rename'), item('report', true), item('share')]);
	assert.deepEqual(
		ordered.map((i) => i.id),
		['rename', 'share', 'delete', 'report'],
	);
});

test('selecting an item runs its action; a disabled one does nothing', () => {
	let ran = 0;
	const on = { ...item('a'), onSelect: () => ran++ };
	assert.equal(selectItem(on), true);
	assert.equal(ran, 1);
	assert.equal(selectItem({ ...on, disabled: true }), false);
	assert.equal(ran, 1);
	assert.equal(selectItem(item('link')), true);
});

test('a disabled item keeps its place and its shape', () => {
	const items = [item('a'), { ...item('b'), disabled: true }, item('delete', true)];
	assert.deepEqual(menuOrder(items).map((i) => i.id), ['a', 'b', 'delete']);
	assert.equal(fitsAsButtons([item('a'), { ...item('b'), disabled: true }]), true);
});

const menuSource = readFileSync(new URL('../components/ActionMenu.svelte', import.meta.url), 'utf8');

test('a disabled row is announced and focusable, never natively disabled', () => {
	const rows = menuSource.match(/aria-disabled=\{item\.disabled\}/g) ?? [];
	assert.equal(rows.length, 4, 'the link and button forms of a row and of a labelled button each say aria-disabled');
	assert.doesNotMatch(menuSource, /\sdisabled=\{/, 'a natively disabled row drops out of the arrow-key order and is skipped by screen readers');
	assert.equal(menuSource.match(/Item\) \{\s*if \(item\.disabled\) return;/g)?.length, 2, 'a click on a disabled row does nothing and leaves the menu open; its link has no href to follow');
	assert.match(menuSource, /href=\{item\.disabled \? undefined : item\.href\}/);
});
