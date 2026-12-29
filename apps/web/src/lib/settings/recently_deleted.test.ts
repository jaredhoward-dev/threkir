// What the Recently deleted page decides, and that nothing offers it while its
// switch is off. Invocation:
//   npx tsx --test src/lib/settings/recently_deleted.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { insideIfBranch } from '../core/svelte_if_guard';
import { en } from '../i18n/locales/en';
import {
	atRunVersion,
	NO_VERSION,
	bulkDeleteOutcome,
	daysLeft,
	deletedItemsPage,
	isRecentlyDeletedOff,
	isRunInUse,
	parseRestoreResult,
	rowAfterRemoval,
	runDelete,
	runsInTrash,
	type DeleteChoice,
	type DeletedItemRow,
} from './recently_deleted';
import { DELETED_ITEM_KIND_KEYS, RESTORE_RESULTS } from './recently_deleted_copy';

const MIGRATION = readFileSync(
	resolve('../backend/supabase/migrations/20280422110000_deleted_items.sql'),
	'utf8',
);

function row(over: Partial<DeletedItemRow> = {}): DeletedItemRow {
	return {
		item_kind: 'food',
		item_id: '11111111-1111-4111-8111-111111111111',
		name: 'Porridge',
		item_date: '2026-12-20T08:00:00+00:00',
		deleted_at: '2026-12-21T10:00:00.123456+00:00',
		expires_at: '2027-01-18T10:00:00.123456+00:00',
		...over,
	};
}

test('a full page hands on the last deleted_at untouched, and a short page ends the list', () => {
	const rows = [row(), row({ item_kind: 'gym_workout', deleted_at: '2026-12-20T10:00:00.654321+00:00' })];
	assert.equal(deletedItemsPage(rows, 2).before, '2026-12-20T10:00:00.654321+00:00');
	assert.equal(deletedItemsPage(rows, 3).before, null);
	assert.equal(deletedItemsPage([], 3).before, null);
});

test('two kinds sharing an id are two rows', () => {
	const { items } = deletedItemsPage([row(), row({ item_kind: 'gym_workout' })], 20);
	assert.equal(new Set(items.map((i) => i.key)).size, 2);
});

test('a blank name reads as no name', () => {
	const { items } = deletedItemsPage([row({ name: '  ' }), row({ name: null }), row({ name: ' Oats ' })], 20);
	assert.deepEqual(items.map((i) => i.name), [null, null, 'Oats']);
});

test('a run gone on Strava is marked, and a row from an older database is not', () => {
	const { items } = deletedItemsPage([row({ item_kind: 'run', gone_on_strava: true }), row()], 20);
	assert.deepEqual(items.map((i) => i.goneOnStrava), [true, false]);
});

test('a kind this build does not know is left out, and the page after it can still be read', () => {
	const page = deletedItemsPage([row(), row({ item_kind: 'route', deleted_at: '2026-12-01T10:00:00.5+00:00' })], 2);
	assert.deepEqual(page.items.map((i) => i.kind), ['food']);
	assert.equal(page.before, '2026-12-01T10:00:00.5+00:00');
});

test('days left: 28 just after deleting, rounded up, and 0 inside the last day', () => {
	const expires = '2027-01-18T10:00:00.000Z';
	const at = (msBefore: number) => Date.parse(expires) - msBefore;
	const HOUR = 60 * 60 * 1000;
	assert.equal(daysLeft(expires, at(28 * 24 * HOUR - 5000)), 28);
	assert.equal(daysLeft(expires, at(25 * HOUR)), 2);
	assert.equal(daysLeft(expires, at(24 * HOUR)), 1);
	assert.equal(daysLeft(expires, at(24 * HOUR - 1)), 0);
	assert.equal(daysLeft(expires, at(-HOUR)), 0);
});

test('the page says something about every answer restore_deleted_item can give', () => {
	const from = MIGRATION.indexOf('function public.restore_deleted_item(');
	const body = MIGRATION.slice(from, MIGRATION.indexOf('function public.list_deleted_items(', from));
	const answers = new Set(
		[...body.matchAll(/^\s*return (.+);$/gm)].flatMap(([, expr]) =>
			[...expr.matchAll(/(?:^|then |else )'([a-z_]+)'/g)].map((m) => m[1]),
		),
	);
	assert.deepEqual([...answers].sort(), Object.keys(RESTORE_RESULTS).sort());
	for (const answer of answers) assert.equal(parseRestoreResult(answer), answer);
	assert.equal(parseRestoreResult('later'), null);
	assert.equal(parseRestoreResult(null), null);
});

test('only a conflict leaves the item in the list, because only then is it still in the trash', () => {
	const staying = Object.entries(RESTORE_RESULTS).filter(([, r]) => !r.leaves).map(([k]) => k);
	assert.deepEqual(staying, ['conflict']);
});

test('off is the switch refusing, and no other failure', () => {
	assert.match(MIGRATION, /is not switched on' using errcode = 'feature_not_supported'/);
	assert.equal(isRecentlyDeletedOff({ code: '0A000' }), true);
	for (const e of [{ code: '42501' }, new TypeError('Failed to fetch'), null, undefined, '0A000']) {
		assert.equal(isRecentlyDeletedOff(e), false);
	}
});

test('focus goes to the row that takes the removed one’s place, else the one before, else none', () => {
	assert.equal(rowAfterRemoval(['a', 'b', 'c'], 'b'), 'c');
	assert.equal(rowAfterRemoval(['a', 'b', 'c'], 'c'), 'b');
	assert.equal(rowAfterRemoval(['a'], 'a'), null);
	assert.equal(rowAfterRemoval(['a'], 'z'), null);
});

test('a saved meal and a recipe are listed as kinds of their own, with no day', () => {
	const { items } = deletedItemsPage(
		[row({ item_kind: 'saved_meal', name: 'Race breakfast', item_date: null }), row({ item_kind: 'recipe', name: 'Rice bowl', item_date: null })],
		20,
	);
	assert.deepEqual(items.map((i) => [i.kind, i.name, i.itemDate]), [
		['saved_meal', 'Race breakfast', null],
		['recipe', 'Rice bowl', null],
	]);
	assert.equal(en[DELETED_ITEM_KIND_KEYS.saved_meal], 'Saved meal');
	assert.equal(en[DELETED_ITEM_KIND_KEYS.recipe], 'Recipe');
});

test('deleting a saved meal or a recipe goes through the trash, with the choice the dialog gave', () => {
	const data = readFileSync(resolve('src/lib/core/data.ts'), 'utf8');
	assert.match(data, /export async function deleteMealTemplate\(id: string, choice: DeleteChoice\): Promise<DeleteOutcome> \{\s*return deleteItem\('saved_meal', id, choice,/);
	assert.match(data, /export async function deleteRecipe\(id: string, choice: DeleteChoice\): Promise<DeleteOutcome> \{\s*return deleteItem\('recipe', id, choice,/);
	const page = readFileSync(resolve('src/routes/nutrition/+page.svelte'), 'utf8');
	const dialogs = [...page.matchAll(/<DeleteItemDialog[\s\S]*?\/>/g)].map((d) => d[0]);
	assert.deepEqual(dialogs.map((d) => d.match(/kind="(\w+)"/)?.[1]), ['saved_meal', 'recipe']);
	for (const dialog of dialogs) assert.match(dialog, /returnFocus=\{afterDelete\}/);
	assert.doesNotMatch(page, /<ConfirmDialog/);
});

test('the copy gives the period the database keeps', () => {
	const days = MIGRATION.match(/deleted_item_lifetime\(\)[\s\S]*?interval '(\d+) days'/)?.[1];
	assert.ok(days);
	for (const key of ['recentlyDeleted.emptyBody', 'recentlyDeleted.choice', 'recentlyDeleted.moved'] as const) {
		assert.match(en[key], new RegExp(`\\b${days} days\\b`), key);
	}
	for (const key of Object.values(DELETED_ITEM_KIND_KEYS)) assert.ok(en[key]);
});

test('the only standing way in is the Account row, and it stays hidden until the switch is known to be on', () => {
	const account = readFileSync(resolve('src/routes/settings/account/+page.svelte'), 'utf8');
	assert.match(account, /let deletedEnabled = \$state\(false\);/);
	const template = account.slice(account.lastIndexOf('</script>'));
	const links = [...template.matchAll(/\/settings\/account\/deleted/g)];
	assert.equal(links.length, 1);
	assert.ok(insideIfBranch(template, 'deletedEnabled')(links[0].index));
	for (const file of ['src/routes/settings/+layout.svelte', 'src/lib/settings/settings_search.ts']) {
		assert.doesNotMatch(readFileSync(resolve(file), 'utf8'), /account\/deleted/, file);
	}
});

const OFF = { code: '0A000' };
const BROKEN = { code: '57014' };

/// Runs one delete and lists what was called, in order.
async function deleteWith(
	choice: DeleteChoice,
	answers: { move?: unknown; eraseCopy?: unknown; remove?: unknown },
): Promise<{ calls: string[]; outcome?: string; error?: unknown }> {
	const calls: string[] = [];
	const step = (name: 'move' | 'eraseCopy' | 'remove') => async () => {
		calls.push(name);
		const answer = answers[name];
		if (typeof answer === 'object' && answer !== null) throw answer;
		return answer as never;
	};
	try {
		const outcome = await runDelete(choice, {
			move: step('move'),
			eraseCopy: step('eraseCopy'),
			remove: step('remove'),
		});
		return { calls, outcome };
	} catch (error) {
		return { calls, error };
	}
}

test('while the trash is on, a delete goes there and removes nothing itself', async () => {
	for (const choice of ['restorable', 'unasked'] as const) {
		assert.deepEqual(await deleteWith(choice, { move: 'moved' }), { calls: ['move'], outcome: 'trashed' });
		assert.deepEqual(await deleteWith(choice, { move: 'not_found' }), { calls: ['move'], outcome: 'deleted' });
	}
});

test('while it is off, a delete nobody promised a restore for is the permanent one', async () => {
	assert.deepEqual(await deleteWith('unasked', { move: OFF }), { calls: ['move', 'remove'], outcome: 'deleted' });
});

test('a restore that was promised is never swapped for a permanent delete', async () => {
	assert.deepEqual(await deleteWith('restorable', { move: OFF }), { calls: ['move'], error: OFF });
});

test('a move that fails, or answers something unknown, deletes nothing', async () => {
	for (const choice of ['restorable', 'unasked'] as const) {
		assert.deepEqual(await deleteWith(choice, { move: BROKEN }), { calls: ['move'], error: BROKEN });
		for (const move of ['later', undefined]) {
			const { calls, error } = await deleteWith(choice, { move });
			assert.deepEqual(calls, ['move']);
			assert.ok(error instanceof Error);
		}
	}
});

test('delete for good clears an older copy from the trash first, then the item', async () => {
	for (const eraseCopy of [true, false, OFF]) {
		assert.deepEqual(await deleteWith('for_good', { eraseCopy }), {
			calls: ['eraseCopy', 'remove'],
			outcome: 'deleted',
		});
	}
	assert.deepEqual(await deleteWith('for_good', { eraseCopy: BROKEN }), { calls: ['eraseCopy'], error: BROKEN });
	assert.deepEqual(await deleteWith('for_good', { eraseCopy: false, remove: BROKEN }), {
		calls: ['eraseCopy', 'remove'],
		error: BROKEN,
	});
});

const fulfilled = (value: 'trashed' | 'deleted') => ({ status: 'fulfilled', value }) as const;
const rejected = (reason: unknown) => ({ status: 'rejected', reason }) as const;

test('a bulk delete says which runs can be restored, which are gone and which are still there', () => {
	const results = [fulfilled('trashed'), rejected(BROKEN), fulfilled('deleted'), fulfilled('trashed')];
	assert.deepEqual(bulkDeleteOutcome(['a', 'b', 'c', 'd'], results, 'restorable'), {
		trashed: ['a', 'd'],
		deleted: ['c'],
		failed: ['b'],
		inUse: 0,
		off: null,
	});
});

test('a bulk delete counts the runs that could not go because they are in use', () => {
	const results = [rejected({ code: '55006' }), rejected(BROKEN), rejected({ code: '55006' })];
	const out = bulkDeleteOutcome(['a', 'b', 'c'], results, 'for_good');
	assert.equal(out.inUse, 2);
	assert.deepEqual(out.failed, ['a', 'b', 'c']);
});

test('a bulk delete that promised a restore and lost the trash part way asks again', () => {
	const results = [fulfilled('trashed'), rejected(OFF), rejected(BROKEN)];
	const out = bulkDeleteOutcome(['a', 'b', 'c'], results, 'restorable');
	assert.equal(out.off, OFF);
	assert.deepEqual(out.failed, ['b', 'c']);
	assert.equal(bulkDeleteOutcome(['b'], [rejected(OFF)], 'for_good').off, null);
});

test('a run the database will not delete now is told apart from a failure', () => {
	const runs = readFileSync(resolve('../backend/supabase/migrations/20280501100000_deleted_runs.sql'), 'utf8');
	assert.equal((runs.match(/using errcode = 'object_in_use'/g) ?? []).length, 2);
	assert.equal(isRunInUse({ code: '55006' }), true);
	for (const e of [OFF, BROKEN, null, new Error('x')]) assert.equal(isRunInUse(e), false);
});

test('runs have a switch of their own, and the dialog asks for the one its kind needs', () => {
	const api = readFileSync(resolve('src/lib/settings/recently_deleted_api.ts'), 'utf8');
	assert.match(api, /kind === 'run' \? 'runs' : 'items'/);
	assert.match(api, /which === 'runs'\s*\? supabase\.rpc\('move_to_trash', \{ p_kind: 'run', p_id: NO_RUN \}\)/);
	const dialog = readFileSync(resolve('src/lib/components/DeleteItemDialog.svelte'), 'utf8');
	assert.match(dialog, /trashIsOn\(kind\)/);
});

test('the trashed run ids follow every page and leave out other kinds', async () => {
	const asked: (string | null)[] = [];
	const pages = [
		deletedItemsPage(
			[row({ item_kind: 'run', item_id: 'a', deleted_at: 'first', distance_m: 5000, duration_s: 1800 }), row({ item_id: 'f', deleted_at: 'second' })],
			2,
		),
		deletedItemsPage(
			[row({ item_id: 'g', deleted_at: 'third' }), row({ item_id: 'h', deleted_at: 'fourth' })],
			2,
		),
		deletedItemsPage([row({ item_kind: 'run', item_id: 'b' })], 2),
	];
	const ids = await runsInTrash(async (before) => {
		asked.push(before);
		return pages[asked.length - 1];
	});
	assert.deepEqual([...ids.keys()], ['a', 'b']);
	assert.deepEqual([...ids.values()].map((r) => [r.distanceM, r.durationS]), [[5000, 1800], [null, null]]);
	assert.deepEqual(asked, [null, 'second', 'fourth']);
});

test('the trashed run ids are empty while the trash is off', async () => {
	const ids = await runsInTrash(async () => {
		throw { code: '0A000' };
	});
	assert.equal(ids.size, 0);
});

test('a page of the trash that cannot be read is thrown, not a shorter list', async () => {
	const first = deletedItemsPage([row({ item_kind: 'run', item_id: 'a' })], 1);
	await assert.rejects(
		runsInTrash(async (before) => {
			if (before === null) return first;
			throw new Error('network');
		}),
		/network/,
	);
});

test('a delete of a run names the version it read, and reads again when that moved on', async () => {
	const stamps = ['s1', 's2'];
	const sent: unknown[] = [];
	const answer = await atRunVersion(
		async () => ({ updated_at: stamps.shift() ?? null }),
		async (at) => {
			sent.push(at);
			return at === 's2' ? 'moved' : 'changed';
		},
	);
	assert.equal(answer, 'moved');
	assert.deepEqual(sent, ['s1', 's2']);
});

test('a run that was not there is named by a version no run has', async () => {
	const sent: unknown[] = [];
	const send = async (at: unknown) => {
		sent.push(at);
		return 'not_found';
	};
	assert.equal(await atRunVersion(async () => null, send), 'not_found');
	await atRunVersion(async () => ({ updated_at: null }), send);
	assert.deepEqual(sent, [NO_VERSION, undefined]);
});

test('a run that keeps changing, or could not be read, is not deleted', async () => {
	let sent = 0;
	await assert.rejects(atRunVersion(async () => ({ updated_at: 's' }), async () => (sent++, 'changed')));
	assert.equal(sent, 3);
	await assert.rejects(
		atRunVersion(
			async () => {
				throw new Error('offline');
			},
			async () => (sent++, 'moved'),
		),
	);
	assert.equal(sent, 3);
});
