// Invocation: npx tsx --test src/lib/social/own_answer.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { CHANGE_READ_LIMIT_MS, ReadOrder } from '../runs/change_reads';
import type { RowChange } from './event_page_change';
import { isAnswer, OwnAnswer } from './own_answer';

const AT = '2026-07-04T10:00:00+00:00';
const key = { event_id: 'e1', user_id: 'me', instance_start: AT };
const going = {
	...key,
	status: 'going',
	course_id: null as string | null,
	attendance: null as string | null,
	offer_expires_at: null as string | null,
	order_id: null as string | null,
	joined_at: '2026-06-01T08:00:00.123456+00:00'
};
const wrote = (row: object): RowChange => ({ eventType: 'UPDATE', new: row, old: key });
const dropped: RowChange = { eventType: 'DELETE', new: {}, old: key };

test('the change is the answer only when every column says so', () => {
	const left = { deleted: false, row: going };
	assert.equal(isAnswer(wrote(going), left), true);
	assert.equal(isAnswer({ ...wrote(going), eventType: 'INSERT' }, left), true);
	assert.equal(isAnswer(wrote({ ...going, instance_start: '2026-07-04T10:00:00Z' }), left), true, 'the same instant');
	for (const other of [
		{ status: 'maybe' },
		{ course_id: 'c2' },
		{ attendance: 'attended' },
		{ offer_expires_at: AT },
		{ order_id: 'o1' },
		{ joined_at: '2026-06-02T08:00:00+00:00' },
		{ instance_start: '2026-07-11T10:00:00+00:00' }
	]) {
		assert.equal(isAnswer(wrote({ ...going, ...other }), left), false, JSON.stringify(other));
	}
	const { attendance: _, ...partial } = going;
	assert.equal(isAnswer(wrote(partial), left), false, 'a row that does not say all of it');
	assert.equal(isAnswer(dropped, left), false);
});

test('a place given up is known by its key, which may be another event\'s', () => {
	const left = { deleted: true, row: key };
	assert.equal(isAnswer(dropped, left), true);
	assert.equal(isAnswer({ ...dropped, old: { ...key, event_id: 'e2' } }, left), false);
	assert.equal(isAnswer({ ...dropped, old: { ...key, instance_start: '2026-07-11T10:00:00+00:00' } }, left), false);
	assert.equal(isAnswer(wrote(going), left), false);
});

/// A page that answers and reads as the event page does.
function bench() {
	const order = new ReadOrder();
	const timers = new Map<number, { fn: () => void; ms: number }>();
	let next = 1;
	let asked = 0;
	let owed = false;
	const own = new OwnAnswer(
		{ read: () => asked++, owed: () => owed },
		{
			setTimeout: (fn, ms) => {
				timers.set(next, { fn, ms });
				return next++;
			},
			clearTimeout: (h) => void timers.delete(h as number)
		}
	);
	const begin = (instance = AT) => {
		const done = own.reading();
		const turn = order.begin();
		return {
			draw: () => (own.drewWhole(instance, turn), done()),
			fail: done
		};
	};
	return {
		own,
		timers,
		begin,
		asked: () => asked,
		owe: () => (owed = true),
		took: (row: typeof going | null) =>
			own.took(row ? { deleted: false, row } : { deleted: true, row: key }, order.begin()),
		press(row: typeof going | null) {
			const done = own.answering();
			this.took(row);
			begin().draw();
			done();
		}
	};
}

test('an answer costs the one read made after it, whenever its change comes', () => {
	for (const row of [going, null]) {
		const change = row ? wrote(row) : dropped;
		const late = bench();
		late.press(row);
		late.own.changed(change);
		assert.equal(late.asked(), 0, 'after the read');

		const during = bench();
		const done = during.own.answering();
		during.own.changed(change);
		during.took(row);
		during.begin().draw();
		assert.equal(during.asked(), 0);
		done();
		assert.equal(during.asked(), 0, 'before the write was answered');
		assert.equal(during.timers.size, 0);
	}
});

test('a change made elsewhere is read, and so is one that undoes it', () => {
	const b = bench();
	b.press(going);
	b.own.changed(wrote({ ...going, attendance: 'attended' }));
	assert.equal(b.asked(), 1);
	// The read for the mark is still out, and may draw it.
	b.own.changed(wrote(going));
	assert.equal(b.asked(), 2, 'looks like the answer, but is not its change');
});

test('a change that lands while the read after the answer is out is read', () => {
	const b = bench();
	const done = b.own.answering();
	b.took(going);
	const read = b.begin();
	b.own.changed(wrote(going));
	b.own.changed(wrote({ ...going, status: 'maybe' }));
	b.own.changed(wrote(going));
	read.draw();
	assert.equal(b.asked(), 0);
	done();
	assert.equal(b.asked(), 2);
});

test('one answer accounts for one change', () => {
	const b = bench();
	b.press(going);
	b.own.changed(wrote(going));
	b.own.changed(wrote(going));
	assert.equal(b.asked(), 1);
});

test('the change is read when the read after the answer does not show it for certain', () => {
	const failed = bench();
	const done = failed.own.answering();
	failed.took(going);
	failed.begin().fail();
	done();
	failed.own.changed(wrote(going));
	assert.equal(failed.asked(), 1, 'the read failed');

	const before = bench();
	const old = before.begin();
	before.took(going);
	old.draw();
	before.own.changed(wrote(going));
	assert.equal(before.asked(), 1, 'the read began before the answer');

	const older = bench();
	const slow = older.begin();
	older.press(going);
	older.own.changed(wrote(going));
	assert.equal(older.asked(), 1, 'an older read is still out and may yet draw');
	slow.fail();

	const elsewhere = bench();
	elsewhere.took(going);
	elsewhere.begin('2026-07-11T10:00:00+00:00').draw();
	elsewhere.own.changed(wrote(going));
	assert.equal(elsewhere.asked(), 1, 'another date was read');

	const owing = bench();
	owing.press(going);
	owing.owe();
	owing.own.changed(wrote(going));
	assert.equal(owing.asked(), 1, 'the page says a read failed');
});

test('an answer that was refused leaves nothing to skip', () => {
	const b = bench();
	const done = b.own.answering();
	b.own.changed(wrote(going));
	b.begin().draw();
	done();
	assert.equal(b.asked(), 1);
});

test('a press that never ends does not hold a change for good', () => {
	const b = bench();
	b.own.answering();
	b.took(going);
	b.begin();
	b.own.changed(wrote(going));
	const [limit] = [...b.timers.values()];
	assert.equal(limit.ms, CHANGE_READ_LIMIT_MS);
	assert.equal(b.asked(), 0);
	limit.fn();
	assert.equal(b.asked(), 1);
});

test('a page that is left reads nothing more', () => {
	const b = bench();
	const done = b.own.answering();
	b.own.changed(wrote(going));
	b.own.dispose();
	assert.equal(b.timers.size, 0);
	done();
	assert.equal(b.asked(), 0);
});
