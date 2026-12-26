import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
	COURSE_GROUP_RUNS_PAGE,
	COURSE_GROUP_RUNS_READ_MAX,
	COURSE_GROUP_RUNS_SHOWN,
	courseGroupRunsCapped,
	courseGroupRunsMore,
	fetchCourseGroupRuns,
	upcomingCourseGroupRuns,
	type CourseGroupRunRow,
} from './course_group_runs.ts';

const NOW = new Date('2026-12-12T12:00:00Z'); // a Saturday

function row(over: Partial<CourseGroupRunRow>): CourseGroupRunRow {
	return {
		id: 'e1',
		title: 'Saturday loop',
		starts_at: '2026-12-14T18:00:00Z',
		timezone: 'UTC',
		recurrence_freq: null,
		recurrence_byday: null,
		recurrence_until: null,
		recurrence_count: null,
		park_course_id: 'course-a',
		clubs: { name: 'Riverside', slug: 'riverside', kind: 'club' },
		...over,
	};
}

const HOST = { name: 'Sam', slug: 'host-abc123', kind: 'host' };

test('lists runs soonest first, ties by id, across courses', () => {
	const runs = upcomingCourseGroupRuns(
		[
			row({ id: 'late', starts_at: '2026-12-20T09:00:00Z' }),
			row({ id: 'b', starts_at: '2026-12-13T09:00:00Z', park_course_id: 'course-b' }),
			row({ id: 'a', starts_at: '2026-12-13T09:00:00Z' }),
		],
		NOW,
	);
	assert.deepEqual(
		runs.map((r) => [r.id, r.courseId]),
		[
			['a', 'course-a'],
			['b', 'course-b'],
			['late', 'course-a'],
		],
	);
});

test('a one-off that has started is dropped; one starting now is kept', () => {
	const runs = upcomingCourseGroupRuns(
		[
			row({ id: 'past', starts_at: '2026-12-12T11:59:59Z' }),
			row({ id: 'now', starts_at: NOW.toISOString() }),
		],
		NOW,
	);
	assert.deepEqual(runs.map((r) => r.id), ['now']);
});

test('a weekly series is one row at its next occurrence', () => {
	const [run, ...rest] = upcomingCourseGroupRuns(
		[
			row({
				id: 'sat',
				starts_at: '2025-12-06T13:00:00Z', // Saturday 08:00 New York
				timezone: 'America/New_York',
				recurrence_freq: 'weekly',
				recurrence_byday: ['SA'],
			}),
		],
		NOW,
	);
	assert.equal(rest.length, 0);
	assert.equal(run.next.toISOString(), '2026-12-12T13:00:00.000Z');
	assert.equal(run.timezone, 'America/New_York');
});

test('a called-off occurrence is skipped, in either rendering of the instant', () => {
	const series = row({
		id: 'sat',
		starts_at: '2025-12-06T13:00:00Z',
		timezone: 'America/New_York',
		recurrence_freq: 'weekly',
		recurrence_byday: ['SA'],
	});
	const [run] = upcomingCourseGroupRuns([series], NOW, {
		cancelled: new Map([['sat', ['2026-12-12T13:00:00+00:00']]]),
	});
	assert.equal(run.next.toISOString(), '2026-12-19T13:00:00.000Z');
});

test('a series past its until-date, and a called-off one-off, are dropped', () => {
	const runs = upcomingCourseGroupRuns(
		[
			row({
				id: 'ended',
				starts_at: '2025-12-06T13:00:00Z',
				recurrence_freq: 'weekly',
				recurrence_byday: ['SA'],
				recurrence_until: '2026-12-01T00:00:00Z',
			}),
			row({ id: 'off', starts_at: '2026-12-14T18:00:00Z' }),
		],
		NOW,
		{ cancelled: new Map([['off', ['2026-12-14T18:00:00+00:00']]]) },
	);
	assert.deepEqual(runs, []);
});

test('a club event links its club page and names the club', () => {
	const [run] = upcomingCourseGroupRuns([row({ id: 'e9' })], NOW);
	assert.equal(run.href, '/clubs/riverside/events/e9');
	assert.equal(run.hostName, 'Riverside');
	assert.equal(run.hostRun, false);
});

test('a posted run links its own page and names its host', () => {
	const [run] = upcomingCourseGroupRuns([row({ id: 'e9', clubs: [HOST] })], NOW);
	assert.equal(run.href, '/events/e9');
	assert.equal(run.hostName, 'Sam');
	assert.equal(run.hostRun, true);
});

test('a row with no course, no readable club, or a repeated id is dropped', () => {
	const runs = upcomingCourseGroupRuns(
		[row({ id: 'nocourse', park_course_id: null }), row({ id: 'noclub', clubs: null }), row({ id: 'ok' }), row({ id: 'ok' })],
		NOW,
	);
	assert.deepEqual(runs.map((r) => r.id), ['ok']);
});

test('every upcoming run is returned, so the ones past the first block can be shown', () => {
	const rows = Array.from({ length: COURSE_GROUP_RUNS_SHOWN + 3 }, (_, i) =>
		row({ id: `e${i}`, starts_at: new Date(NOW.getTime() + (20 - i) * 3_600_000).toISOString() }),
	);
	const runs = upcomingCourseGroupRuns(rows, NOW);
	assert.deepEqual(
		runs.map((r) => r.id),
		rows.map((r) => r.id).reverse(),
	);
});

test('show more offers a page, then what is left, then nothing', () => {
	const total = COURSE_GROUP_RUNS_SHOWN + COURSE_GROUP_RUNS_PAGE + 3;
	let shown = COURSE_GROUP_RUNS_SHOWN;
	const presses: number[] = [];
	for (let n = courseGroupRunsMore(total, shown); n > 0; n = courseGroupRunsMore(total, shown)) {
		presses.push(n);
		shown += n;
	}
	assert.deepEqual(presses, [COURSE_GROUP_RUNS_PAGE, 3]);
	assert.equal(shown, total);
	assert.equal(courseGroupRunsMore(COURSE_GROUP_RUNS_SHOWN, COURSE_GROUP_RUNS_SHOWN), 0);
	assert.equal(courseGroupRunsMore(2, COURSE_GROUP_RUNS_SHOWN), 0);
});

test('a read is capped when it met the row bound or was asked for too many courses', () => {
	assert.equal(courseGroupRunsCapped(COURSE_GROUP_RUNS_READ_MAX - 1, 1), false);
	assert.equal(courseGroupRunsCapped(COURSE_GROUP_RUNS_READ_MAX, 1), true);
	assert.equal(courseGroupRunsCapped(3, COURSE_GROUP_RUNS_READ_MAX), false);
	assert.equal(courseGroupRunsCapped(3, COURSE_GROUP_RUNS_READ_MAX + 1), true);
});

interface Call {
	table: string;
	ops: [string, ...unknown[]][];
}

const RPC = 'rpc:park_course_group_runs';

function fakeClient(answers: Record<string, { data?: unknown[]; error?: { message: string } }>) {
	const calls: Call[] = [];
	const answerOf = (key: string) => ({ data: answers[key]?.data ?? [], error: answers[key]?.error ?? null });
	const client = {
		rpc(fn: string, args: unknown) {
			calls.push({ table: `rpc:${fn}`, ops: [['args', args]] });
			return Promise.resolve(answerOf(`rpc:${fn}`));
		},
		from(table: string) {
			const call: Call = { table, ops: [] };
			calls.push(call);
			const answer = answerOf(table);
			const builder: Record<string, unknown> = {
				then: (resolve: (v: typeof answer) => unknown) => Promise.resolve(answer).then(resolve),
			};
			for (const op of ['select', 'in', 'gte']) {
				builder[op] = (...args: unknown[]) => {
					call.ops.push([op, ...args]);
					return builder;
				};
			}
			return builder;
		},
	};
	return { client: client as never, calls };
}

test('the read is the server read over the courses, and asks nothing else for no rows', async () => {
	const { client, calls } = fakeClient({});
	assert.deepEqual(await fetchCourseGroupRuns(client, ['course-a', 'course-b'], NOW), { runs: [], capped: false });
	assert.deepEqual(calls, [{ table: RPC, ops: [['args', { p_course_ids: ['course-a', 'course-b'] }]] }]);
});

test('the course ids sent are cut to the server bound', async () => {
	const { client, calls } = fakeClient({});
	await fetchCourseGroupRuns(client, Array.from({ length: 130 }, (_, i) => `c${i}`), NOW);
	assert.equal((calls[0].ops[0][1] as { p_course_ids: string[] }).p_course_ids.length, 100);
});

test('no courses reads nothing', async () => {
	const { client, calls } = fakeClient({});
	assert.deepEqual(await fetchCourseGroupRuns(client, [], NOW), { runs: [], capped: false });
	assert.equal(calls.length, 0);
});

test('a read that filled the server bound says so, and keeps every run it holds', async () => {
	const full = Array.from({ length: COURSE_GROUP_RUNS_READ_MAX }, (_, i) => row({ id: `e${i}` }));
	const { client } = fakeClient({ [RPC]: { data: full } });
	const list = await fetchCourseGroupRuns(client, ['course-a'], NOW);
	assert.equal(list.runs.length, COURSE_GROUP_RUNS_READ_MAX);
	assert.equal(list.capped, true);
	const { client: under } = fakeClient({ [RPC]: { data: full.slice(1) } });
	assert.equal((await fetchCourseGroupRuns(under, ['course-a'], NOW)).capped, false);
});

test('a failed read throws, so the caller can tell it from none', async () => {
	const { client } = fakeClient({ [RPC]: { error: { message: 'boom' } } });
	await assert.rejects(fetchCourseGroupRuns(client, ['course-a'], NOW), /boom/);
});

test('a failed called-off read throws rather than list a called-off run', async () => {
	const { client } = fakeClient({ [RPC]: { data: [row({})] }, event_exceptions: { error: { message: 'x' } } });
	await assert.rejects(fetchCourseGroupRuns(client, ['course-a'], NOW));
});

test('the rows the server returns are listed as they come: flag and blocks are its answer, not a client read', async () => {
	const { client, calls } = fakeClient({
		[RPC]: { data: [row({ id: 'posted', clubs: HOST }), row({ id: 'club' })] },
		event_exceptions: { data: [{ event_id: 'club', instance_start: '2026-12-14T18:00:00Z' }] },
	});
	const { runs } = await fetchCourseGroupRuns(client, ['course-a'], NOW);
	assert.deepEqual(runs.map((r) => [r.id, r.hostRun]), [['posted', true]]);
	assert.deepEqual(calls.map((c) => c.table), [RPC, 'event_exceptions']);
	assert.deepEqual(
		calls[1].ops.filter(([op]) => op !== 'select'),
		[
			['in', 'event_id', ['posted', 'club']],
			['gte', 'instance_start', NOW.toISOString()],
		],
	);
});
