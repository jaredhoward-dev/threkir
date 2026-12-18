import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	SESSION_RESUME_TTL_MS,
	accrueActiveMs,
	isResumeExpired,
	measuredDurationS,
	parseResume,
	resolveResume,
	resumePacing,
	resumeResults,
	serializeResume,
	type SessionResumeRecord
} from './session_resume';
import { expandSessionSteps, type SessionPlanItemInput } from './session_steps';

function item(over: Partial<SessionPlanItemInput>): SessionPlanItemInput {
	return {
		id: 'a',
		block_id: null,
		position: 0,
		movement_name: 'Plank',
		kind: 'hold',
		duration_s: 30,
		reps: null,
		per_side: false,
		tempo: null,
		cue: null,
		...over
	};
}

const plan = expandSessionSteps({
	blocks: [],
	items: [
		item({ id: 'a', position: 0 }),
		item({ id: 'b', position: 1, kind: 'reps', duration_s: null, reps: 10, movement_name: 'Squat' }),
		item({ id: 'c', position: 2, per_side: true, movement_name: 'Pigeon' })
	]
});

function record(over: Partial<SessionResumeRecord> = {}): SessionResumeRecord {
	return {
		v: 1,
		planId: 'p1',
		planUpdatedAt: '2026-12-18T10:00:00Z',
		planTitle: 'Morning flow',
		stepIndex: 1,
		stepKey: 'b:1',
		phase: 'running',
		startedAtMs: 1000,
		savedAtMs: 61000,
		activeMs: 45000,
		results: resumeResults(plan.steps, [{ status: 'completed', actualS: 30 }]),
		checkin: null,
		...over
	};
}

test('a record round-trips through serialize and parse', () => {
	const r = record({ checkin: { label: 'Energy', score: 4 } });
	assert.deepEqual(parseResume(serializeResume(r)), r);
});

test('null, corrupt JSON, a non-object and a wrong version parse as null', () => {
	assert.equal(parseResume(null), null);
	assert.equal(parseResume('{not json'), null);
	assert.equal(parseResume('[1,2]'), null);
	assert.equal(parseResume(JSON.stringify({ ...record(), v: 2 })), null);
});

test('a missing or mistyped field parses as null', () => {
	assert.equal(parseResume(JSON.stringify({ ...record(), planId: '' })), null);
	assert.equal(parseResume(JSON.stringify({ ...record(), stepIndex: -1 })), null);
	assert.equal(parseResume(JSON.stringify({ ...record(), activeMs: 1.5 })), null);
	assert.equal(parseResume(JSON.stringify({ ...record(), phase: 'sprinting' })), null);
	const bad = { ...record(), results: [{ ...record().results[0], status: 'done' }] };
	assert.equal(parseResume(JSON.stringify(bad)), null);
});

test('a malformed check-in reads as null without failing the record', () => {
	const raw = JSON.stringify({ ...record(), checkin: { label: 'Energy', score: 'high' } });
	const parsed = parseResume(raw);
	assert.notEqual(parsed, null);
	assert.equal(parsed?.checkin, null);
	const missing = JSON.parse(serializeResume(record()));
	delete missing.checkin;
	assert.equal(parseResume(JSON.stringify(missing))?.checkin, null);
});

test('a record expires 12 h after it was last saved', () => {
	const r = record();
	assert.equal(isResumeExpired(r, r.savedAtMs + SESSION_RESUME_TTL_MS), false);
	assert.equal(isResumeExpired(r, r.savedAtMs + SESSION_RESUME_TTL_MS + 1), true);
});

test('an unchanged plan resumes at the recorded step with its outcomes', () => {
	const r = record();
	const out = resolveResume(r, plan.steps, r.planUpdatedAt, r.savedAtMs);
	assert.equal(out.mode, 'resume');
	if (out.mode !== 'resume') return;
	assert.equal(out.index, 1);
	assert.deepEqual(out.outcomes, [{ status: 'completed', actualS: 30 }, null, null, null]);
});

test('an expired record offers Save as partial only', () => {
	const r = record();
	const out = resolveResume(r, plan.steps, r.planUpdatedAt, r.savedAtMs + SESSION_RESUME_TTL_MS + 1);
	assert.deepEqual(out, { mode: 'partial_only' });
});

test('a changed plan resumes by step key when every key is still there', () => {
	const changed = expandSessionSteps({
		blocks: [],
		items: [
			item({ id: 'z', position: 0, movement_name: 'New warm-up' }),
			item({ id: 'a', position: 1 }),
			item({ id: 'b', position: 2, kind: 'reps', duration_s: null, reps: 10 })
		]
	});
	const r = record();
	const out = resolveResume(r, changed.steps, '2026-12-18T11:00:00Z', r.savedAtMs);
	assert.equal(out.mode, 'resume');
	if (out.mode !== 'resume') return;
	assert.equal(out.index, 2);
	assert.deepEqual(out.outcomes, [null, { status: 'completed', actualS: 30 }, null]);
});

test('a changed plan that lost the current step or a done step offers Save as partial only', () => {
	const r = record();
	const noCurrent = expandSessionSteps({ blocks: [], items: [item({ id: 'a' })] });
	assert.deepEqual(resolveResume(r, noCurrent.steps, 'x', r.savedAtMs), { mode: 'partial_only' });
	const noDone = expandSessionSteps({
		blocks: [],
		items: [item({ id: 'b', kind: 'reps', duration_s: null, reps: 10 })]
	});
	assert.deepEqual(resolveResume(r, noDone.steps, 'x', r.savedAtMs), { mode: 'partial_only' });
});

test('a moved step index on the same version still resolves by key', () => {
	const r = record({ stepIndex: 3 });
	const out = resolveResume(r, plan.steps, r.planUpdatedAt, r.savedAtMs);
	assert.equal(out.mode === 'resume' && out.index, 1);
});

test('resume enters a timed step waiting and a reps step running, never mid-countdown', () => {
	const outcomes = [null, null, null, null];
	const timed = resumePacing(plan.steps, 0, outcomes, 500);
	assert.equal(timed.phase, 'waiting');
	assert.equal(timed.lastTapMs, null);
	assert.equal(resumePacing(plan.steps, 1, outcomes, 500).phase, 'running');
	assert.equal(resumePacing(plan.steps, 4, outcomes, 500).phase, 'done');
});

test('resume results carry each done step and its key, in step order', () => {
	const results = resumeResults(plan.steps, [
		{ status: 'completed', actualS: 30 },
		{ status: 'skipped', actualS: null },
		null,
		null
	]);
	assert.deepEqual(
		results.map((r) => [r.key, r.status, r.actualDurationS, r.targetDurationS]),
		[
			['a:1', 'completed', 30, 30],
			['b:1', 'skipped', null, null]
		]
	);
});

test('active time accrues except over a pause or after done', () => {
	assert.equal(accrueActiveMs(1000, 'running', 0, 250), 1250);
	assert.equal(accrueActiveMs(1000, 'waiting', 0, 250), 1250);
	assert.equal(accrueActiveMs(1000, 'lead_in', 0, 250), 1250);
	assert.equal(accrueActiveMs(1000, 'paused', 0, 250), 1000);
	assert.equal(accrueActiveMs(1000, 'done', 0, 250), 1000);
	assert.equal(accrueActiveMs(1000, 'running', 250, 0), 1000);
});

test('the measured duration is whole seconds of active time, null when none ran', () => {
	assert.equal(measuredDurationS(0), null);
	assert.equal(measuredDurationS(400), null);
	assert.equal(measuredDurationS(1500), 2);
	assert.equal(measuredDurationS(754_400), 754);
});
