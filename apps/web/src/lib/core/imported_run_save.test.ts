import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { NEAR_RUN_RULE } from '../integrations/strava_other_upload';
import { saveImportedRow } from './imported_run_save';

const RUN = { started_at: '2026-05-11T10:00:00Z', distance_m: 5000, duration_s: 1500, source: 'garmin' };
const near = (id: string, over: object = {}) => ({
	id,
	outcome: 'near',
	started_at: '2026-05-11T10:01:00+00:00',
	distance_m: 5050,
	duration_s: 1490,
	source: 'strava',
	...over,
});
const saved = { ...near('new'), outcome: 'saved' };

/// Answers in turn, the last one again, and keeps what each call was asked.
function server(...answers: Array<{ data?: ReturnType<typeof near>[]; code?: string }>) {
	const asked: string[][] = [];
	return {
		asked,
		ask: async (seen: string[], toleranceS: number) => {
			assert.equal(toleranceS, 180);
			asked.push([...seen]);
			const { data, code } = answers[Math.min(asked.length, answers.length) - 1];
			return code ? { data: null, error: { code, message: code } } : { data: data ?? [], error: null };
		},
	};
}

test('a run Strava delivered since the importer read its list is already here', async () => {
	const s = server({ data: [near('warm-up', { distance_m: 900 }), near('strava')] });
	assert.deepEqual(await saveImportedRow(RUN, NEAR_RUN_RULE, s.ask), { alreadyHere: 'strava' });
	assert.equal(s.asked.length, 1);
});

test('a near run that is another run is compared once, and this one is saved', async () => {
	const s = server({ data: [near('warm-up', { distance_m: 900 })] }, { data: [saved] });
	assert.equal(await saveImportedRow(RUN, NEAR_RUN_RULE, s.ask), 'new');
	assert.deepEqual(s.asked, [[], ['warm-up']]);
});

test('a repeat from the same source that ended before this one began is kept', async () => {
	const lap = { ...RUN, distance_m: 400, duration_s: 80 };
	const first = near('lap', { started_at: '2026-05-11T09:58:00Z', distance_m: 400, duration_s: 80, source: 'garmin' });
	const s = server({ data: [first] }, { data: [saved] });
	assert.equal(await saveImportedRow(lap, NEAR_RUN_RULE, s.ask), 'new');
	const underWay = server({ data: [{ ...first, started_at: '2026-05-11T09:59:00Z' }] });
	assert.deepEqual(await saveImportedRow(lap, NEAR_RUN_RULE, underWay.ask), { alreadyHere: 'lap' });
});

test('one held under its external id, one kept nowhere and an older database are told apart', async () => {
	const held = server({ data: [{ ...near('there', { distance_m: 1 }), outcome: 'held' }] });
	assert.deepEqual(await saveImportedRow(RUN, NEAR_RUN_RULE, held.ask), { alreadyHere: 'there' });
	assert.equal(await saveImportedRow(RUN, NEAR_RUN_RULE, server({ data: [] }).ask), null);
	assert.equal(await saveImportedRow(RUN, NEAR_RUN_RULE, server({ code: 'PGRST202' }).ask), undefined);
});

test('a refusal, and an account that keeps changing, are errors and not an answer', async () => {
	await assert.rejects(saveImportedRow(RUN, NEAR_RUN_RULE, server({ code: '23514' }).ask), { code: '23514' });
	const changing = server({ data: [near('a', { distance_m: 900 })] });
	await assert.rejects(saveImportedRow(RUN, NEAR_RUN_RULE, changing.ask), /kept changing/);
	assert.equal(changing.asked.length, 5);
});

test('of several runs that could be it, the closest start and then the closest distance is it', async () => {
	const first = near('lap-1', { started_at: '2026-05-11T09:58:00Z' });
	const second = near('lap-2', { started_at: '2026-05-11T10:00:01Z', distance_m: 5100 });
	const nearer = near('lap-2b', { started_at: '2026-05-11T10:00:01Z', distance_m: 5010 });
	for (const data of [
		[first, second, nearer],
		[nearer, second, first],
	]) {
		assert.deepEqual(await saveImportedRow(RUN, NEAR_RUN_RULE, server({ data }).ask), { alreadyHere: 'lap-2b' });
	}
});

test('a lap another source brought does not take the next lap, and one that does not say how long it lasted does', async () => {
	const lap = { ...RUN, started_at: '2026-05-11T10:02:30Z', distance_m: 400, duration_s: 80 };
	const first = near('lap-1', { started_at: '2026-05-11T10:00:00Z', distance_m: 400, duration_s: 80 });
	assert.equal(await saveImportedRow(lap, NEAR_RUN_RULE, server({ data: [first] }, { data: [saved] }).ask), 'new');
	for (const source of ['strava', 'garmin']) {
		const unknown = server({ data: [{ ...first, duration_s: 0, source }] });
		assert.deepEqual(await saveImportedRow(lap, NEAR_RUN_RULE, unknown.ask), { alreadyHere: 'lap-1' });
	}
});
