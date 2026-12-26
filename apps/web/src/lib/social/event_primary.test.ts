import { test } from 'node:test';
import assert from 'node:assert/strict';
import { RACE_ARM_AFTER_MS, RACE_ARM_LEAD_MS, raceDirectorPrimary, registerButtonDrawn } from './event_primary';

const START = '2026-07-04T09:00:00.000Z';
const startMs = new Date(START).getTime();
const director = {
	isRaceDirector: true,
	athletic: true,
	startMode: 'host_go' as const,
	status: null,
	instanceStart: START,
	calledOff: false,
	nowMs: startMs,
};

test('raceDirectorPrimary: Arm race from two hours before the start until two hours after it', () => {
	assert.equal(raceDirectorPrimary({ ...director, nowMs: startMs - RACE_ARM_LEAD_MS - 1 }), null);
	assert.equal(raceDirectorPrimary({ ...director, nowMs: startMs - RACE_ARM_LEAD_MS }), 'arm');
	assert.equal(raceDirectorPrimary(director), 'arm');
	assert.equal(raceDirectorPrimary({ ...director, nowMs: startMs + RACE_ARM_AFTER_MS - 1 }), 'arm');
	assert.equal(raceDirectorPrimary({ ...director, nowMs: startMs + RACE_ARM_AFTER_MS }), null);
});

test('raceDirectorPrimary: a cancelled session can be armed again, a finished or running one cannot', () => {
	assert.equal(raceDirectorPrimary({ ...director, status: 'cancelled' }), 'arm');
	assert.equal(raceDirectorPrimary({ ...director, status: 'finished' }), null);
	assert.equal(raceDirectorPrimary({ ...director, status: 'running' }), null);
});

test('raceDirectorPrimary: Fire GO while armed, whatever the clock says', () => {
	assert.equal(raceDirectorPrimary({ ...director, status: 'armed', nowMs: startMs - 10 * RACE_ARM_LEAD_MS }), 'go');
	assert.equal(raceDirectorPrimary({ ...director, status: 'armed', instanceStart: null }), 'go');
});

test('raceDirectorPrimary: nothing for a runner, a class, a scheduled or self-timed race, or a called-off occurrence', () => {
	assert.equal(raceDirectorPrimary({ ...director, isRaceDirector: false }), null);
	assert.equal(raceDirectorPrimary({ ...director, isRaceDirector: false, status: 'armed' }), null);
	assert.equal(raceDirectorPrimary({ ...director, athletic: false }), null);
	assert.equal(raceDirectorPrimary({ ...director, startMode: 'scheduled' }), null);
	assert.equal(raceDirectorPrimary({ ...director, startMode: 'self_timed', status: 'armed' }), null);
	assert.equal(raceDirectorPrimary({ ...director, calledOff: true }), null);
	assert.equal(raceDirectorPrimary({ ...director, instanceStart: null }), null);
	assert.equal(raceDirectorPrimary({ ...director, instanceStart: 'not a date' }), null);
});

test('registerButtonDrawn: follows the register box branch by branch', () => {
	assert.equal(registerButtonDrawn({ signedIn: false, state: 'sold_out', offer: 'none' }), true);
	assert.equal(registerButtonDrawn({ signedIn: true, state: 'unknown', offer: 'offered' }), false);
	assert.equal(registerButtonDrawn({ signedIn: true, state: 'already_registered', offer: 'offered' }), false);
	assert.equal(registerButtonDrawn({ signedIn: true, state: 'sold_out', offer: 'offered' }), true);
	assert.equal(registerButtonDrawn({ signedIn: true, state: 'sold_out', offer: 'none' }), false);
	assert.equal(registerButtonDrawn({ signedIn: true, state: 'sales_closed', offer: 'none' }), false);
	assert.equal(registerButtonDrawn({ signedIn: true, state: 'open', offer: 'none' }), true);
	assert.equal(registerButtonDrawn({ signedIn: true, state: 'sold_out', offer: 'waiting' }), false);
	assert.equal(registerButtonDrawn({ signedIn: true, state: null, offer: 'none' }), true);
});
