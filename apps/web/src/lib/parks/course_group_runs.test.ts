import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
	COURSE_GROUP_RUNS_SHOWN,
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
		clubs: { name: 'Riverside', slug: 'riverside', kind: 'club', owner_id: 'owner-1' },
		...over,
	};
}

const HOST = { name: 'Sam', slug: 'host-abc123', kind: 'host', owner_id: 'sam' };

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

test('posted runs leave the list while the flag is off; club events stay', () => {
	const runs = upcomingCourseGroupRuns([row({ id: 'posted', clubs: HOST }), row({ id: 'club' })], NOW, {
		hostRunsShown: false,
	});
	assert.deepEqual(runs.map((r) => r.id), ['club']);
});

test('a posted run by a host the reader blocked is left out; a club event by the same owner is not', () => {
	const runs = upcomingCourseGroupRuns(
		[
			row({ id: 'posted', clubs: HOST }),
			row({ id: 'club', clubs: { name: 'Hills', slug: 'hills', kind: 'club', owner_id: 'sam' } }),
		],
		NOW,
		{ blockedHostIds: new Set(['sam']) },
	);
	assert.deepEqual(runs.map((r) => r.id), ['club']);
});

test('a row with no course, no readable club, or a repeated id is dropped', () => {
	const runs = upcomingCourseGroupRuns(
		[row({ id: 'nocourse', park_course_id: null }), row({ id: 'noclub', clubs: null }), row({ id: 'ok' }), row({ id: 'ok' })],
		NOW,
	);
	assert.deepEqual(runs.map((r) => r.id), ['ok']);
});

test('the list is capped after sorting, so the cap keeps the soonest', () => {
	const rows = Array.from({ length: COURSE_GROUP_RUNS_SHOWN + 3 }, (_, i) =>
		row({ id: `e${i}`, starts_at: new Date(NOW.getTime() + (20 - i) * 3_600_000).toISOString() }),
	);
	const runs = upcomingCourseGroupRuns(rows, NOW);
	assert.equal(runs.length, COURSE_GROUP_RUNS_SHOWN);
	assert.equal(runs[0].id, `e${COURSE_GROUP_RUNS_SHOWN + 2}`);
	assert.deepEqual(upcomingCourseGroupRuns(rows, NOW, { limit: 2 }).length, 2);
});

interface Call {
	table: string;
	ops: [string, ...unknown[]][];
}

function fakeClient(tables: Record<string, { data?: unknown[]; error?: { message: string } }>) {
	const calls: Call[] = [];
	const client = {
		from(table: string) {
			const call: Call = { table, ops: [] };
			calls.push(call);
			const answer = { data: tables[table]?.data ?? [], error: tables[table]?.error ?? null };
			const builder: Record<string, unknown> = {
				then: (resolve: (v: typeof answer) => unknown) => Promise.resolve(answer).then(resolve),
			};
			for (const op of ['select', 'in', 'or', 'order', 'limit', 'eq', 'gte']) {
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

const SIGNED_OUT = { userId: null, hostRunsEnabled: async () => true };

test('the read filters on the courses and on what can still be ahead, and asks nothing else for no rows', async () => {
	const { client, calls } = fakeClient({});
	assert.deepEqual(await fetchCourseGroupRuns(client, ['course-a', 'course-b'], SIGNED_OUT, NOW), []);
	assert.deepEqual(calls.map((c) => c.table), ['events']);
	const ops = new Map(calls[0].ops.map(([op, ...args]) => [op, args]));
	assert.deepEqual(ops.get('in'), ['park_course_id', ['course-a', 'course-b']]);
	const iso = NOW.toISOString();
	assert.equal(
		(ops.get('or') as string[])[0],
		`starts_at.gte.${iso},and(recurrence_freq.not.is.null,recurrence_until.is.null),and(recurrence_freq.not.is.null,recurrence_until.gte.${iso})`,
	);
});

test('no courses reads nothing', async () => {
	const { client, calls } = fakeClient({});
	assert.deepEqual(await fetchCourseGroupRuns(client, [], SIGNED_OUT, NOW), []);
	assert.equal(calls.length, 0);
});

test('a failed events read throws, so the caller can tell it from none', async () => {
	const { client } = fakeClient({ events: { error: { message: 'boom' } } });
	await assert.rejects(fetchCourseGroupRuns(client, ['course-a'], SIGNED_OUT, NOW), /boom/);
});

test('a failed called-off read throws rather than list a called-off run', async () => {
	const { client } = fakeClient({ events: { data: [row({})] }, event_exceptions: { error: { message: 'x' } } });
	await assert.rejects(fetchCourseGroupRuns(client, ['course-a'], SIGNED_OUT, NOW));
});

test('the flag is asked only when a posted run is a candidate, and a failed ask hides posted runs', async () => {
	let asked = 0;
	const clubOnly = fakeClient({ events: { data: [row({ id: 'club' })] } });
	await fetchCourseGroupRuns(
		clubOnly.client,
		['course-a'],
		{
			userId: null,
			hostRunsEnabled: async () => {
				asked += 1;
				return true;
			},
		},
		NOW,
	);
	assert.equal(asked, 0);

	const mixed = fakeClient({ events: { data: [row({ id: 'posted', clubs: HOST }), row({ id: 'club' })] } });
	const runs = await fetchCourseGroupRuns(
		mixed.client,
		['course-a'],
		{ userId: null, hostRunsEnabled: () => Promise.reject(new Error('down')) },
		NOW,
	);
	assert.deepEqual(runs.map((r) => r.id), ['club']);
});

test('a signed-in reader has their blocked hosts read and left out; a failed block read hides posted runs', async () => {
	const events = { data: [row({ id: 'posted', clubs: HOST }), row({ id: 'club' })] };
	const reader = { userId: 'me', hostRunsEnabled: async () => true };

	const blocked = fakeClient({ events, user_blocks: { data: [{ blocked_id: 'sam' }] } });
	assert.deepEqual((await fetchCourseGroupRuns(blocked.client, ['course-a'], reader, NOW)).map((r) => r.id), ['club']);
	const blockCall = blocked.calls.find((c) => c.table === 'user_blocks')!;
	assert.deepEqual(
		blockCall.ops.filter(([op]) => op !== 'select'),
		[
			['eq', 'blocker_id', 'me'],
			['in', 'blocked_id', ['sam']],
		],
	);

	const clear = fakeClient({ events, user_blocks: { data: [] } });
	assert.deepEqual((await fetchCourseGroupRuns(clear.client, ['course-a'], reader, NOW)).map((r) => r.id), ['club', 'posted']);

	const failed = fakeClient({ events, user_blocks: { error: { message: 'x' } } });
	assert.deepEqual((await fetchCourseGroupRuns(failed.client, ['course-a'], reader, NOW)).map((r) => r.id), ['club']);

	const signedOut = fakeClient({ events });
	await fetchCourseGroupRuns(signedOut.client, ['course-a'], SIGNED_OUT, NOW);
	assert.equal(signedOut.calls.some((c) => c.table === 'user_blocks'), false);
});
