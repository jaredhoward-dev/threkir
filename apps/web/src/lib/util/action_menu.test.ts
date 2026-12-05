import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fitsAsButtons, menuOrder, type ActionMenuItem } from './action_menu.ts';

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
