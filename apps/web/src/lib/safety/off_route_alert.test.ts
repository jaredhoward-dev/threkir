import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	OffRouteEscalation,
	offRouteEscalationEnabled,
	OFF_ROUTE_ALERT_DISTANCE_M,
	OFF_ROUTE_ALERT_FRESH_MS,
	OFF_ROUTE_ALERT_RETRY_MS,
	OFF_ROUTE_ALERT_SUSTAIN_MS,
	type OffRouteReading,
} from './off_route_alert';

const NOW = 1_700_000_000_000;
const OVER = OFF_ROUTE_ALERT_DISTANCE_M + 10;
const SUSTAIN = OFF_ROUTE_ALERT_SUSTAIN_MS;

/// A reading taken at `atMs` from a fix of that same instant, joined and
/// unpaused unless said otherwise.
function at(atMs: number, offRouteM: number | null, over: Partial<OffRouteReading> = {}): OffRouteReading {
	return { joined: true, offRouteM, fixAtMs: atMs, paused: false, ...over };
}

/// Feed one fresh reading a second from `fromMs` to `toMs` inclusive, and
/// report whether any of them asked for a send.
function run(e: OffRouteEscalation, fromMs: number, toMs: number, offRouteM: number | null, over: Partial<OffRouteReading> = {}): boolean {
	let asked = false;
	for (let t = fromMs; t <= toMs; t += 1000) {
		if (e.update(at(t, offRouteM, over), t)) asked = true;
	}
	return asked;
}

test('on-route never asks for an alert', () => {
	const e = new OffRouteEscalation();
	assert.equal(run(e, NOW, NOW + SUSTAIN * 3, 10), false);
	assert.equal(e.due, false);
});

test('a sustained departure asks once the window is reached, not before', () => {
	const e = new OffRouteEscalation();
	assert.equal(e.update(at(NOW, OVER), NOW), false, 'clock starts');
	assert.equal(e.update(at(NOW + SUSTAIN - 1, OVER), NOW + SUSTAIN - 1), false, 'still within window');
	assert.equal(e.update(at(NOW + SUSTAIN, OVER), NOW + SUSTAIN), true, 'window reached');
	assert.equal(e.due, true);
});

test('at exactly the threshold distance the clock does not run', () => {
	const e = new OffRouteEscalation();
	assert.equal(run(e, NOW, NOW + SUSTAIN * 2, OFF_ROUTE_ALERT_DISTANCE_M), false);
});

test('a dip back on-route resets the sustain clock (debounce)', () => {
	const e = new OffRouteEscalation();
	assert.equal(e.update(at(NOW, OVER), NOW), false);
	assert.equal(e.update(at(NOW + SUSTAIN - 1, 0), NOW + SUSTAIN - 1), false);
	assert.equal(e.update(at(NOW + SUSTAIN, OVER), NOW + SUSTAIN), false, 'the clock restarted');
	assert.equal(e.update(at(NOW + SUSTAIN * 2, OVER), NOW + SUSTAIN * 2), true);
});

test('nothing is armed until the route has been joined', () => {
	// On the way to the start the runner is further off the line than any
	// departure, for as long as the walk takes.
	const e = new OffRouteEscalation();
	assert.equal(run(e, NOW, NOW + SUSTAIN * 4, 600, { joined: false }), false);
	assert.equal(e.due, false);
	// Joined, then gone: the window is counted from after the join.
	const joinedAt = NOW + SUSTAIN * 4 + 1000;
	assert.equal(e.update(at(joinedAt, 5), joinedAt), false);
	assert.equal(run(e, joinedAt + 1000, joinedAt + SUSTAIN, OVER), false);
	assert.equal(e.update(at(joinedAt + 1000 + SUSTAIN, OVER), joinedAt + 1000 + SUSTAIN), true);
});

test('an old fix repeated on every tick does not count', () => {
	// The signal drops with the runner 85 m off; the recorder re-emits that
	// fix each second. Ninety seconds of it is not ninety seconds off course.
	const e = new OffRouteEscalation();
	assert.equal(e.update(at(NOW, OVER), NOW), false);
	let asked = false;
	for (let t = NOW + 1000; t <= NOW + SUSTAIN * 3; t += 1000) {
		if (e.update(at(NOW, OVER), t)) asked = true;
	}
	assert.equal(asked, false);
	assert.equal(e.due, false);
	// The fix is still fresh for a few seconds, then the clock stops; when
	// fixes return the window starts again from there.
	const back = NOW + SUSTAIN * 3 + 1000;
	assert.equal(run(e, back, back + SUSTAIN - 1000, OVER), false);
	assert.equal(e.update(at(back + SUSTAIN, OVER), back + SUSTAIN), true);
});

test('a fix is fresh up to the limit and not a millisecond past it', () => {
	const e = new OffRouteEscalation(OFF_ROUTE_ALERT_DISTANCE_M, 10_000);
	assert.equal(e.update(at(NOW, OVER), NOW), false);
	const edge = NOW + OFF_ROUTE_ALERT_FRESH_MS;
	assert.equal(e.update(at(NOW, OVER), edge), true, 'aged exactly the limit: still counted');
	const f = new OffRouteEscalation(OFF_ROUTE_ALERT_DISTANCE_M, 10_000);
	assert.equal(f.update(at(NOW, OVER), NOW), false);
	assert.equal(f.update(at(NOW, OVER), edge + 1), false, 'past the limit: the clock stops');
	assert.equal(f.update(at(NOW, OVER, { fixAtMs: null }), NOW + 1000), false, 'no fix at all');
});

test('a break does not count, and does not carry the clock across it', () => {
	const e = new OffRouteEscalation();
	assert.equal(run(e, NOW, NOW + SUSTAIN - 2000, OVER), false);
	// Paused at a café 85 m off the route for ten minutes.
	assert.equal(run(e, NOW + SUSTAIN, NOW + SUSTAIN + 600_000, OVER, { paused: true }), false);
	assert.equal(e.due, false);
	const resumed = NOW + SUSTAIN + 601_000;
	assert.equal(run(e, resumed, resumed + SUSTAIN - 1000, OVER), false, 'counted from the resume');
	assert.equal(e.update(at(resumed + SUSTAIN, OVER), resumed + SUSTAIN), true);
});

test('an unknown or non-finite distance stops the clock and spends nothing', () => {
	for (const bogus of [null, NaN, Infinity, -Infinity]) {
		const e = new OffRouteEscalation();
		assert.equal(run(e, NOW, NOW + SUSTAIN * 5, bogus), false, `${bogus} must never ask`);
		assert.equal(e.due, false);
		const later = NOW + SUSTAIN * 6;
		assert.equal(run(e, later, later + SUSTAIN - 1000, 500), false);
		assert.equal(e.update(at(later + SUSTAIN, 500), later + SUSTAIN), true, 'a real departure still asks');
	}
});

test('no reading at all resets the clock the way an unknown distance does', () => {
	const e = new OffRouteEscalation();
	assert.equal(e.update(at(NOW, OVER), NOW), false);
	assert.equal(e.update(null, NOW + 1000), false);
	assert.equal(e.update(at(NOW + SUSTAIN, OVER), NOW + SUSTAIN), false);
});

test('a backwards clock step re-anchors instead of wedging the window', () => {
	const e = new OffRouteEscalation();
	assert.equal(e.update(at(NOW, 500), NOW), false, 'anchor at NOW');
	// NTP corrects the device clock back an hour mid-run.
	const back = NOW - 3_600_000;
	assert.equal(e.update(at(back, 500), back), false, 're-anchored, window restarts');
	assert.equal(e.update(at(back + SUSTAIN - 1, 500), back + SUSTAIN - 1), false);
	assert.equal(e.update(at(back + SUSTAIN, 500), back + SUSTAIN), true);
});

test('the alert is not spent until the server answers', () => {
	const e = new OffRouteEscalation();
	run(e, NOW, NOW + SUSTAIN - 1000, OVER);
	const due = NOW + SUSTAIN;
	assert.equal(e.update(at(due, OVER), due), true, 'first send');
	// While that send is in the air nothing else is asked for.
	assert.equal(run(e, due + 1000, due + 5000, OVER), false);
	assert.equal(e.answered, false);
	e.sendFailed(due + 5000);
	assert.equal(e.due, true, 'no answer: still owed');
	e.update(at(due + 5000, OVER), due + 5000);
	e.sendAnswered();
	assert.equal(e.answered, true);
	assert.equal(run(e, due + 6000, due + SUSTAIN * 4, OVER), false, 'answered: nothing more this run');
});

test('a failed send is retried after each wait, the last wait repeating', () => {
	const e = new OffRouteEscalation();
	run(e, NOW, NOW + SUSTAIN - 1000, OVER);
	let t = NOW + SUSTAIN;
	assert.equal(e.update(at(t, OVER), t), true);
	const waits = [...OFF_ROUTE_ALERT_RETRY_MS, OFF_ROUTE_ALERT_RETRY_MS.at(-1)!];
	for (const wait of waits) {
		e.sendFailed(t);
		assert.equal(e.update(at(t + wait - 1, OVER), t + wait - 1), false, `inside the ${wait} ms wait`);
		t += wait;
		assert.equal(e.update(at(t, OVER), t), true, `retry after ${wait} ms`);
	}
});

test('an owed alert survives a pause, a lost signal and an unknown distance', () => {
	// Each is also what trouble looks like, so none calls the alert off.
	const e = new OffRouteEscalation();
	run(e, NOW, NOW + SUSTAIN - 1000, OVER);
	const due = NOW + SUSTAIN;
	assert.equal(e.update(at(due, OVER), due), true);
	e.sendFailed(due);
	const retry = due + OFF_ROUTE_ALERT_RETRY_MS[0];
	assert.equal(e.update(at(due, OVER, { paused: true }), retry - 2000), false);
	assert.equal(e.update(at(due, null), retry - 1000), false);
	assert.equal(e.due, true);
	assert.equal(e.update(at(due, OVER), retry), true, 'retried off a stale fix');
});

test('a fresh fix back on the route withdraws an alert that never got through', () => {
	const e = new OffRouteEscalation();
	run(e, NOW, NOW + SUSTAIN - 1000, OVER);
	const due = NOW + SUSTAIN;
	assert.equal(e.update(at(due, OVER), due), true);
	e.sendFailed(due);
	assert.equal(e.update(at(due + 5000, 10), due + 5000), false);
	assert.equal(e.due, false);
	const retry = due + OFF_ROUTE_ALERT_RETRY_MS[0];
	assert.equal(e.update(at(retry, 10), retry), false, 'nothing is sent for a runner back on course');
	// A later departure has to be sustained again.
	assert.equal(run(e, retry + 1000, retry + SUSTAIN, OVER), false);
	assert.equal(e.update(at(retry + 1000 + SUSTAIN, OVER), retry + 1000 + SUSTAIN), true);
});

test('interrupt stops the clock without calling off an owed alert', () => {
	const e = new OffRouteEscalation();
	run(e, NOW, NOW + SUSTAIN - 1000, OVER);
	e.interrupt();
	assert.equal(e.update(at(NOW + SUSTAIN, OVER), NOW + SUSTAIN), false, 'the window restarted');
	assert.equal(e.update(at(NOW + SUSTAIN * 2, OVER), NOW + SUSTAIN * 2), true);
	e.sendFailed(NOW + SUSTAIN * 2);
	e.interrupt();
	assert.equal(e.due, true);
});

test('reset() re-arms an answered escalation', () => {
	const e = new OffRouteEscalation();
	run(e, NOW, NOW + SUSTAIN, OVER);
	e.sendAnswered();
	e.reset();
	assert.equal(e.answered, false);
	assert.equal(run(e, NOW, NOW + SUSTAIN - 1000, OVER), false);
	assert.equal(e.update(at(NOW + SUSTAIN, OVER), NOW + SUSTAIN), true);
});

test('custom threshold + sustain are honoured', () => {
	const e = new OffRouteEscalation(200, 30_000);
	assert.equal(e.update(at(NOW, 150), NOW), false);
	assert.equal(e.update(at(NOW, 250), NOW), false);
	assert.equal(run(e, NOW + 1000, NOW + 29_000, 250), false);
	assert.equal(e.update(at(NOW + 30_000, 250), NOW + 30_000), true);
});

test('offRouteEscalationEnabled: truthy only for explicit affirmatives', () => {
	for (const v of ['1', 'true', 'TRUE', 'yes', 'on', ' On ']) {
		assert.equal(offRouteEscalationEnabled(v), true, `${v} should enable`);
	}
});

test('offRouteEscalationEnabled: fail-closed for unset / falsy', () => {
	for (const v of [undefined, null, '', '0', 'false', 'off', 'no', 'maybe']) {
		assert.equal(offRouteEscalationEnabled(v), false, `${v} should stay off`);
	}
});
