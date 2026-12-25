import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { clubLogoMenuItems, clubLogoSrc } from './club_logo.ts';
import { fitsAsButtons, menuOrder } from '#lib/util/action_menu.ts';

const LOCAL = 'http://127.0.0.1:24321';
const LOGO = `${LOCAL}/storage/v1/object/public/avatars/clubs/11111111-1111-1111-1111-111111111111/logo.jpg?v=1`;

test('an https logo passes whatever the origin', () => {
	const url = 'https://cdn.example.com/avatars/clubs/x/logo.jpg';
	assert.equal(clubLogoSrc(url, LOCAL), url);
	assert.equal(clubLogoSrc(url, null), url);
});

test('an http logo on the configured origin club path passes', () => {
	assert.equal(clubLogoSrc(LOGO, LOCAL), LOGO);
	assert.equal(clubLogoSrc(LOGO, `${LOCAL}/`), LOGO);
});

test('an http URL off the club-logo path is refused', () => {
	assert.equal(clubLogoSrc(`${LOCAL}/storage/v1/object/public/avatars/u1/avatar.jpg`, LOCAL), '');
	assert.equal(clubLogoSrc('http://evil.example/storage/v1/object/public/avatars/clubs/x/logo.jpg', LOCAL), '');
});

test('a look-alike host that only shares the prefix is refused', () => {
	assert.equal(
		clubLogoSrc('http://127.0.0.1:24321.evil.example/storage/v1/object/public/avatars/clubs/x/logo.jpg', LOCAL),
		'',
	);
});

test('a hostile scheme or a malformed origin is refused', () => {
	assert.equal(clubLogoSrc('javascript:alert(1)', LOCAL), '');
	assert.equal(clubLogoSrc(LOGO, 'javascript:'), '');
	assert.equal(clubLogoSrc(LOGO, `${LOCAL}/path`), '');
});

test('no url, or no origin for an http url, falls back to the initial', () => {
	assert.equal(clubLogoSrc(null, LOCAL), '');
	assert.equal(clubLogoSrc('', LOCAL), '');
	assert.equal(clubLogoSrc(LOGO, null), '');
});

const key = (k: string) => k;
const noop = { pick: () => {}, remove: () => {} };

test('a club with no logo offers Add logo alone, which still fits as a button beside Edit club', () => {
	const items = clubLogoMenuItems(false, key, noop);
	assert.deepEqual(
		items.map((i) => [i.label, i.testid, i.destructive ?? false]),
		[['clubLogo.add', 'club-logo-change', false]],
	);
	assert.equal(fitsAsButtons([{ id: 'edit', label: 'edit', icon: 'edit' }, ...items]), true);
});

test('a club with a logo offers Change logo, and Remove logo as the menu-only row that deletes', () => {
	const items = clubLogoMenuItems(true, key, noop);
	assert.deepEqual(
		items.map((i) => [i.label, i.testid, i.destructive ?? false]),
		[
			['clubLogo.change', 'club-logo-change', false],
			['clubLogo.remove', 'club-logo-remove', true],
		],
	);
	const menu = [...items, { id: 'edit', label: 'edit', icon: 'edit' }];
	assert.equal(fitsAsButtons(menu), false);
	assert.equal(menuOrder(menu).at(-1)?.id, 'logo-remove');
});

test('each logo row runs its own handler', () => {
	const calls: string[] = [];
	const items = clubLogoMenuItems(true, key, {
		pick: () => calls.push('pick'),
		remove: () => calls.push('remove'),
	});
	for (const item of items) item.onSelect?.();
	assert.deepEqual(calls, ['pick', 'remove']);
});

test('while an upload or a removal runs, both logo rows are unavailable and say which', () => {
	for (const [busy, status] of [['upload', 'clubLogo.uploading'], ['remove', 'clubLogo.removing']] as const) {
		const items = clubLogoMenuItems(true, key, noop, busy);
		assert.deepEqual(
			items.map((i) => [i.id, i.disabled, i.description]),
			[
				['logo', true, status],
				['logo-remove', true, status],
			],
		);
	}
	const idle = clubLogoMenuItems(true, key, noop);
	assert.deepEqual(idle.map((i) => i.disabled), [false, false]);
	assert.equal(idle[0].description, undefined);
	assert.equal(idle[1].description, 'clubLogo.removeConfirmMessage');
});
