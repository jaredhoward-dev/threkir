import { test } from 'node:test';
import assert from 'node:assert/strict';
import { menuOrder } from '../util/action_menu.ts';
import type { ClubRole } from '../types.ts';
import { canManageClubEvents, clubActionItems, type ClubActionState } from './club_actions.ts';

const key = (k: string) => k;
const calls: string[] = [];
const on = {
	edit: () => calls.push('edit'),
	pickLogo: () => calls.push('pickLogo'),
	removeLogo: () => calls.push('removeLogo'),
	share: () => calls.push('share'),
	report: () => calls.push('report'),
	dispute: () => calls.push('dispute'),
	leave: () => calls.push('leave'),
};

const base: ClubActionState = {
	role: null,
	signedIn: true,
	canShare: true,
	isPublic: true,
	hasLogo: false,
	canDispute: false,
	leaving: false,
	logoBusy: null,
};

const ids = (s: Partial<ClubActionState>) => menuOrder(clubActionItems({ ...base, ...s }, key, on)).map((i) => i.id);

test('a visitor who is not signed in can share a public club and nothing else', () => {
	assert.deepEqual(ids({ signedIn: false }), ['share']);
	assert.deepEqual(ids({ signedIn: false, canShare: false, isPublic: false }), []);
});

test('a signed-in runner who is not a member can share and report, and cannot leave', () => {
	assert.deepEqual(ids({}), ['share', 'report']);
	assert.deepEqual(ids({ canShare: false }), ['report']);
});

test('the organiser of another verified club can also report a public club as that club', () => {
	assert.deepEqual(ids({ canDispute: true }), ['share', 'report', 'dispute']);
	assert.deepEqual(ids({ canDispute: true, role: 'member' }), ['share', 'report', 'dispute', 'leave']);
	assert.deepEqual(ids({ canDispute: true, isPublic: false, canShare: false }), ['report']);
});

test('a member, an event organiser and a race director can share, report and leave', () => {
	for (const role of ['member', 'event_organiser', 'race_director'] as const) {
		assert.deepEqual(ids({ role }), ['share', 'report', 'leave'], role);
		assert.deepEqual(ids({ role, isPublic: false, canShare: false }), ['report', 'leave'], role);
	}
});

test('an admin edits the club and its logo, shares and leaves, and is not offered Report', () => {
	assert.deepEqual(ids({ role: 'admin' }), ['edit', 'logo', 'share', 'leave']);
	assert.deepEqual(ids({ role: 'admin', hasLogo: true }), ['edit', 'logo', 'share', 'logo-remove', 'leave']);
	assert.deepEqual(ids({ role: 'admin', canDispute: true }), ['edit', 'logo', 'share', 'leave']);
});

test('the owner has the admin rows without Leave', () => {
	assert.deepEqual(ids({ role: 'owner' }), ['edit', 'logo', 'share']);
	assert.deepEqual(ids({ role: 'owner', hasLogo: true }), ['edit', 'logo', 'share', 'logo-remove']);
	assert.deepEqual(ids({ role: 'owner', canShare: false, isPublic: false }), ['edit', 'logo']);
});

test('the rows that report or cannot be undone are destructive, and Leave is the last of them', () => {
	const items = clubActionItems({ ...base, role: 'admin', hasLogo: true }, key, on);
	assert.deepEqual(items.filter((i) => i.destructive).map((i) => i.id), ['logo-remove', 'leave']);
	const member = clubActionItems({ ...base, role: 'member', canDispute: true }, key, on);
	assert.deepEqual(member.filter((i) => i.destructive).map((i) => i.id), ['report', 'dispute', 'leave']);
	assert.deepEqual(member.filter((i) => !i.destructive).map((i) => i.id), ['share']);
});

test('each row runs its own handler and keeps the test id its button had', () => {
	calls.length = 0;
	const admin = clubActionItems({ ...base, role: 'admin', hasLogo: true }, key, on);
	const member = clubActionItems({ ...base, role: 'member', canDispute: true }, key, on);
	for (const item of [...admin, ...member.filter((i) => i.id === 'report' || i.id === 'dispute')]) item.onSelect?.();
	assert.deepEqual(calls, ['edit', 'pickLogo', 'removeLogo', 'share', 'leave', 'report', 'dispute']);
	assert.deepEqual(
		[...admin, ...member].map((i) => i.testid).filter((v, i, a) => a.indexOf(v) === i),
		['club-edit', 'club-logo-change', 'club-logo-remove', 'club-share', 'club-leave', 'club-report', 'organiser-dispute-open'],
	);
});

test('Leave is unavailable and says so while leaving; the logo rows while the logo is busy', () => {
	const leaving = clubActionItems({ ...base, role: 'member', leaving: true }, key, on).find((i) => i.id === 'leave');
	assert.equal(leaving?.disabled, true);
	assert.equal(leaving?.label, 'clubHome.leaving');
	const idle = clubActionItems({ ...base, role: 'member' }, key, on).find((i) => i.id === 'leave');
	assert.equal(idle?.disabled, false);
	assert.equal(idle?.label, 'clubHome.leave');
	const busy = clubActionItems({ ...base, role: 'owner', hasLogo: true, logoBusy: 'remove' }, key, on);
	assert.deepEqual(
		busy.map((i) => [i.id, i.disabled ?? false]),
		[['edit', false], ['logo', true], ['logo-remove', true], ['share', false]],
	);
});

test('New event stays a button for the roles that create events', () => {
	const roles: (ClubRole | null)[] = ['owner', 'admin', 'event_organiser', 'race_director', 'member', null];
	assert.deepEqual(roles.filter(canManageClubEvents), ['owner', 'admin', 'event_organiser']);
});
