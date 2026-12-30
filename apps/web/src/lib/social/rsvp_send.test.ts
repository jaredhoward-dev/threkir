import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import type { RsvpStatus } from '../types';
import { DATE_GONE_REFUSAL, isPaidPlaceRefusal, PAID_PLACE_REFUSAL, sendRsvp } from './rsvp_send';

const ATTENDING: RsvpStatus[] = ['going', 'maybe', 'waitlisted'];

function probe(over: { check?: () => Promise<boolean>; send?: () => Promise<unknown> } = {}) {
	const calls: string[] = [];
	return {
		calls,
		check: async () => {
			calls.push('check');
			return over.check ? over.check() : false;
		},
		send: async () => {
			calls.push('send');
			return over.send?.();
		},
	};
}

test('an occurrence the page knows is on is sent without asking again', async () => {
	for (const status of ATTENDING) {
		const p = probe();
		assert.equal(await sendRsvp({ status, calledOff: false, ...p }), 'sent');
		assert.deepEqual(p.calls, ['send']);
	}
});

test('an occurrence the page knows was called off is sent nothing', async () => {
	for (const status of ATTENDING) {
		const p = probe();
		assert.equal(await sendRsvp({ status, calledOff: true, ...p }), 'called_off');
		assert.deepEqual(p.calls, []);
	}
});

test('unread cancellations are asked for once more before the write', async () => {
	const on = probe();
	assert.equal(await sendRsvp({ status: 'going', calledOff: null, ...on }), 'sent');
	assert.deepEqual(on.calls, ['check', 'send']);

	const off = probe({ check: async () => true });
	assert.equal(await sendRsvp({ status: 'going', calledOff: null, ...off }), 'called_off');
	assert.deepEqual(off.calls, ['check']);
});

test('a check that fails throws and sends nothing', async () => {
	const p = probe({
		check: async () => {
			throw new Error('offline');
		},
	});
	await assert.rejects(sendRsvp({ status: 'maybe', calledOff: null, ...p }), /offline/);
	assert.deepEqual(p.calls, ['check']);
});

test('declining is always sent, unchecked', async () => {
	for (const calledOff of [true, false, null]) {
		const p = probe();
		assert.equal(await sendRsvp({ status: 'declined', calledOff, ...p }), 'sent');
		assert.deepEqual(p.calls, ['send']);
	}
});

test('the server refusing a called-off occurrence reads as called off, and nothing else does', async () => {
	const refuse = (message: string) =>
		probe({
			send: async () => {
				throw new Error(message);
			},
		});
	assert.equal(
		await sendRsvp({ status: 'going', calledOff: false, ...refuse('event_occurrence_called_off') }),
		'called_off',
	);
	await assert.rejects(
		sendRsvp({ status: 'going', calledOff: false, ...refuse('event_course_required: pick a course') }),
		/event_course_required/,
	);
});

test('a date the event no longer has reads as gone, a decline included', async () => {
	for (const status of [...ATTENDING, 'declined'] as RsvpStatus[]) {
		const p = probe({
			send: async () => {
				throw new Error('event_occurrence_not_found');
			},
		});
		assert.equal(await sendRsvp({ status, calledOff: false, ...p }), 'date_gone');
	}
});

test('a place the server keeps because it was paid for is said to be so', async () => {
	for (const status of ['maybe', 'declined'] as RsvpStatus[]) {
		const p = probe({
			send: async () => {
				throw new Error('event_place_paid');
			},
		});
		assert.equal(await sendRsvp({ status, calledOff: false, ...p }), 'paid_place');
	}
	assert.equal(isPaidPlaceRefusal(new Error('event_place_paid')), true);
	assert.equal(isPaidPlaceRefusal(new Error('event_order_backs_no_seat_here')), false);
	assert.equal(isPaidPlaceRefusal('event_place_paid'), false);
});

test('the paid-place refusal is the message the migration raises, on web and on the phone', () => {
	assert.ok(
		readFileSync(
			resolve('../backend/supabase/migrations/20280717100000_paid_place_needs_its_cancel.sql'),
			'utf-8',
		).includes(`raise exception '${PAID_PLACE_REFUSAL}'`),
	);
	assert.ok(
		readFileSync(resolve('../mobile_android/lib/social_service.dart'), 'utf-8').includes(
			`error.message == '${PAID_PLACE_REFUSAL}'`,
		),
	);
});

test('taking an answer back throws the paid-place refusal bare, and both run pages show it', () => {
	const data = readFileSync(resolve('src/lib/core/data.ts'), 'utf-8');
	const start = data.indexOf('async function clearRsvp(');
	const body = data.slice(start, data.indexOf('\n}\n', start));
	const bare = body.indexOf('throw new Error(PAID_PLACE_REFUSAL)');
	assert.ok(bare > 0 && bare < body.indexOf('throw dbError(error)'));

	const club = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	assert.match(club, /sent === 'paid_place'\) \{\s*showToast\(m\('clubEvent\.paidPlaceKept'\), 'error'\);/);
	assert.match(club, /isPaidPlaceRefusal\(e\)\) throw e;\s*showToast\(m\('clubEvent\.paidPlaceKept'\), 'error'\);/);
	assert.equal([...club.matchAll(/\bclearRsvp\(/g)].length, 1, 'every clear goes through clearAnswer');
	const run = readFileSync(resolve('src/routes/events/[id]/GroupRunView.svelte'), 'utf-8');
	assert.match(run, /isPaidPlaceRefusal\(e\)\s*\? m\('clubEvent\.paidPlaceKept'\)/);
});

test('the date refusal is the message the migration raises, on web and on the phone', () => {
	assert.ok(
		readFileSync(
			resolve('../backend/supabase/migrations/20280626100000_rsvp_names_a_real_occurrence.sql'),
			'utf-8',
		).includes(`raise exception '${DATE_GONE_REFUSAL}'`),
	);
	assert.ok(
		readFileSync(resolve('../mobile_android/lib/social_service.dart'), 'utf-8').includes(
			`error.message == '${DATE_GONE_REFUSAL}'`,
		),
	);
});

test('both run pages say a date is gone, and the club page lets go of it before reloading', () => {
	const club = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	assert.match(
		club,
		/if \(sent === 'date_gone'\) \{\s*showToast\(m\('clubEvent\.occurrenceMoved'\), 'error'\);\s*activeInstance = null;/,
	);
	const run = readFileSync(resolve('src/routes/events/[id]/GroupRunView.svelte'), 'utf-8');
	assert.match(run, /sent === 'date_gone'\) \{\s*showToast\(m\('clubEvent\.occurrenceMoved'\), 'error'\);/);
});

test('the refusal is the message the migration raises, on web and on the phone', () => {
	const migration = readFileSync(
		resolve('../backend/supabase/migrations/20280331100000_rsvp_refuses_called_off_occurrence.sql'),
		'utf-8',
	);
	assert.match(migration, /raise exception 'event_occurrence_called_off'/);
	assert.match(
		readFileSync(resolve('../mobile_android/lib/social_service.dart'), 'utf-8'),
		/'event_occurrence_called_off'/,
	);
});

// Source-level: data.ts reaches the supabase singleton and the pages are
// .svelte components.
test('a failed cancellations read is carried as unknown, never as "none called off"', () => {
	const data = readFileSync(resolve('src/lib/core/data.ts'), 'utf-8');
	const body = (name: string) => {
		const start = data.indexOf(`async function ${name}(`);
		assert.ok(start >= 0, `${name} not found`);
		return data.slice(start, data.indexOf('\n}\n', start));
	};
	assert.match(body('enrichEvents'), /cancellations_known: exceptionsError == null/);
	assert.match(body('fetchEventExceptions'), /return error \? null :/);
	assert.match(body('isOccurrenceCalledOff'), /if \(error\) throw dbError\(error\)/);
});

test('rsvpEvent throws each refusal bare, before dbError adds the code to the message', () => {
	const data = readFileSync(resolve('src/lib/core/data.ts'), 'utf-8');
	const start = data.indexOf('async function rsvpEvent(');
	const body = data.slice(start, data.indexOf('\n}\n', start));
	for (const refusal of ['CALLED_OFF_REFUSAL', 'DATE_GONE_REFUSAL', 'PAID_PLACE_REFUSAL']) {
		const bare = body.indexOf(`throw new Error(${refusal})`);
		assert.ok(bare > 0 && bare < body.indexOf('throw dbError(error)'), refusal);
	}
});

test('neither run page writes an RSVP except through sendRsvp', () => {
	for (const path of [
		'src/routes/clubs/[slug]/events/[id]/+page.svelte',
		'src/routes/events/[id]/GroupRunView.svelte',
	]) {
		const page = readFileSync(resolve(path), 'utf-8');
		const writes = [...page.matchAll(/\brsvpEvent\(/g)].length;
		const guarded = [...page.matchAll(/send: \(\) => rsvpEvent\(/g)].length;
		assert.equal(guarded, 1, path);
		assert.equal(writes, guarded, `${path} calls rsvpEvent outside sendRsvp`);
	}
});

test('the club event page withholds the calendar on unread cancellations and Join on a called-off occurrence', () => {
	const page = readFileSync(resolve('src/routes/clubs/[slug]/events/[id]/+page.svelte'), 'utf-8');
	const row = page.indexOf('onSelect: addToCalendar,');
	assert.ok(row > 0, 'the calendar is no longer the menu row this test reads');
	const gate = page.lastIndexOf('if (', row);
	assert.match(page.slice(gate, gate + 80), /^if \(!isPast && !activeException && cancellationsKnown && !eventGone\) \{/);
	assert.match(page, /calledOff=\{activeException !== null \|\| !cancellationsKnown\}/);
	const panel = readFileSync(resolve('src/lib/components/RaceStartModePanel.svelte'), 'utf-8');
	assert.match(panel, /\{#if attempt && !calledOff && /);
});
