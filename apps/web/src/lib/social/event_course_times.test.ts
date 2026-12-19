import assert from 'node:assert/strict';
import { test } from 'node:test';
import { fetchEventCourseDistanceM, fetchEventCourseTimes } from './event_course_times.ts';

interface RpcCall {
	fn: string;
	args: Record<string, unknown>;
	options: unknown;
}

function fakeClient(answers: Record<string, { data?: unknown; error?: { message: string; code?: string } }>) {
	const calls: RpcCall[] = [];
	const client = {
		rpc(fn: string, args: Record<string, unknown>, options: unknown) {
			calls.push({ fn, args, options });
			return Promise.resolve({ data: answers[fn]?.data ?? null, error: answers[fn]?.error ?? null });
		},
	};
	return { client: client as never, calls };
}

const time = (userId: string, seconds: number, startedAt = '2026-12-12T09:05:00Z') => ({
	effort_id: `eff-${userId}-${seconds}`,
	run_id: `run-${userId}-${seconds}`,
	user_id: userId,
	started_at: startedAt,
	time_seconds: seconds,
});

const noProfiles = async () => new Map<string, { name: string | null; avatarUrl: string | null }>();

test('an event with its own distance asks the server nothing', async () => {
	const { client, calls } = fakeClient({});
	assert.equal(await fetchEventCourseDistanceM(client, 'e1', 5000), null);
	assert.equal(calls.length, 0);
});

test('an event with no distance reads the derived one over GET, and a non-positive answer is none', async () => {
	const ok = fakeClient({ event_distance_m: { data: 4823.5 } });
	assert.equal(await fetchEventCourseDistanceM(ok.client, 'e1', null), 4823.5);
	assert.deepEqual(ok.calls, [{ fn: 'event_distance_m', args: { p_event_id: 'e1' }, options: { get: true } }]);

	const zero = fakeClient({ event_distance_m: { data: 0 } });
	assert.equal(await fetchEventCourseDistanceM(zero.client, 'e1', undefined), null);
	const missing = fakeClient({ event_distance_m: { data: null } });
	assert.equal(await fetchEventCourseDistanceM(missing.client, 'e1', null), null);
});

test('a failed distance read throws', async () => {
	const { client } = fakeClient({ event_distance_m: { error: { message: 'boom' } } });
	await assert.rejects(fetchEventCourseDistanceM(client, 'e1', null));
});

test('course times are read for one occurrence over GET, fastest first, one line per runner, with names', async () => {
	const { client, calls } = fakeClient({
		event_course_times: {
			data: [time('b', 1500), time('a', 1400), time('b', 1450), { user_id: 'broken' }],
		},
	});
	const asked: string[][] = [];
	const rows = await fetchEventCourseTimes(
		client,
		async (ids) => {
			asked.push([...ids]);
			return new Map([['a', { name: 'Ada', avatarUrl: 'https://example.test/a.png' }]]);
		},
		'e1',
		'2026-12-12T09:00:00Z',
	);
	assert.deepEqual(calls, [
		{
			fn: 'event_course_times',
			args: { p_event_id: 'e1', p_instance: '2026-12-12T09:00:00Z' },
			options: { get: true },
		},
	]);
	assert.deepEqual(
		rows.map((r) => [r.userId, r.seconds, r.name, r.avatarUrl]),
		[
			['a', 1400, 'Ada', 'https://example.test/a.png'],
			['b', 1450, null, null],
		],
	);
	assert.deepEqual(asked, [['a', 'b']]);
});

test('no course times asks for no names', async () => {
	const { client } = fakeClient({ event_course_times: { data: [] } });
	let asked = false;
	const rows = await fetchEventCourseTimes(
		client,
		async () => {
			asked = true;
			return new Map();
		},
		'e1',
		'2026-12-12T09:00:00Z',
	);
	assert.deepEqual(rows, []);
	assert.equal(asked, false);
});

test('a failed times read throws, so the page can tell it from no times', async () => {
	const { client } = fakeClient({ event_course_times: { error: { message: 'boom' } } });
	await assert.rejects(fetchEventCourseTimes(client, noProfiles, 'e1', '2026-12-12T09:00:00Z'));
});
