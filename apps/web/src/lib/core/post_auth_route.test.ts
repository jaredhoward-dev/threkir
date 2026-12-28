import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	CONSENT_PATH,
	ONBOARDING_PATH,
	gateReturnTarget,
	gateUrl,
	holdAppShell,
	pendingGate,
	postAuthDestination,
	signInUrl,
} from './post_auth_route.js';

const fresh = { consent_recorded: true, onboarded_at: null };
const onboarded = { consent_recorded: true, onboarded_at: '2026-10-01T00:00:00Z' };
const unconsented = { consent_recorded: false, onboarded_at: null };

test('pendingGate puts consent ahead of onboarding', () => {
	assert.equal(pendingGate(unconsented), CONSENT_PATH);
	assert.equal(pendingGate({ consent_recorded: false, onboarded_at: '2026-10-01' }), CONSENT_PATH);
	assert.equal(pendingGate(fresh), ONBOARDING_PATH);
	assert.equal(pendingGate(onboarded), null);
});

test('a fresh account signing in to the default landing goes straight to onboarding', () => {
	assert.equal(postAuthDestination(fresh, '/dashboard'), ONBOARDING_PATH);
	assert.equal(postAuthDestination(fresh, '/dashboard?tab=week'), ONBOARDING_PATH);
	assert.equal(postAuthDestination(unconsented, '/dashboard'), CONSENT_PATH);
});

test('an onboarded account keeps its target', () => {
	assert.equal(postAuthDestination(onboarded, '/dashboard'), '/dashboard');
	assert.equal(postAuthDestination(onboarded, '/runs/abc'), '/runs/abc');
});

test('an explicit return_to is left for the layout to judge', () => {
	assert.equal(postAuthDestination(fresh, '/clubs/join/xyz'), '/clubs/join/xyz');
	assert.equal(postAuthDestination(fresh, '/runs/abc'), '/runs/abc');
});

test('a profile that failed to load never diverts to a gate', () => {
	assert.equal(postAuthDestination(null, '/dashboard'), '/dashboard');
});

test('holdAppShell never holds a signed-out visitor or a public surface', () => {
	assert.equal(holdAppShell({ loggedIn: false, gatedPath: true, profile: null, profileFailed: false }), false);
	assert.equal(holdAppShell({ loggedIn: true, gatedPath: false, profile: null, profileFailed: false }), false);
	assert.equal(holdAppShell({ loggedIn: true, gatedPath: false, profile: fresh, profileFailed: false }), false);
});

test('holdAppShell holds a gated page until the profile is known', () => {
	assert.equal(holdAppShell({ loggedIn: true, gatedPath: true, profile: null, profileFailed: false }), true);
});

test('holdAppShell keeps holding while a gate is owed', () => {
	assert.equal(holdAppShell({ loggedIn: true, gatedPath: true, profile: fresh, profileFailed: false }), true);
	assert.equal(holdAppShell({ loggedIn: true, gatedPath: true, profile: unconsented, profileFailed: false }), true);
});

test('holdAppShell releases for an onboarded account and on a failed load', () => {
	assert.equal(holdAppShell({ loggedIn: true, gatedPath: true, profile: onboarded, profileFailed: false }), false);
	assert.equal(holdAppShell({ loggedIn: true, gatedPath: true, profile: null, profileFailed: true }), false);
});

test('a gate redirect carries the requested page as return_to', () => {
	const consent = '/oauth/consent?authorization_id=abc-123';
	assert.equal(
		gateUrl(CONSENT_PATH, consent),
		`${CONSENT_PATH}?return_to=${encodeURIComponent(consent)}`,
	);
	assert.equal(
		gateUrl(ONBOARDING_PATH, '/clubs/join/xyz'),
		`${ONBOARDING_PATH}?return_to=%2Fclubs%2Fjoin%2Fxyz`,
	);
});

test('a gate redirect carries nothing for the default landing, a gate page or an off-origin target', () => {
	assert.equal(gateUrl(CONSENT_PATH, '/dashboard'), CONSENT_PATH);
	assert.equal(gateUrl(CONSENT_PATH, `${ONBOARDING_PATH}?return_to=%2Fruns`), CONSENT_PATH);
	assert.equal(gateUrl(ONBOARDING_PATH, '//evil.example/x'), ONBOARDING_PATH);
	assert.equal(gateUrl(ONBOARDING_PATH, 'https://evil.example/x'), ONBOARDING_PATH);
});

test('a gate page returns to its validated return_to, else the default landing', () => {
	const consent = '/oauth/consent?authorization_id=abc-123';
	const from = (target: string) => gateUrl(CONSENT_PATH, target).split('?')[1] ?? '';
	assert.equal(gateReturnTarget(new URLSearchParams(from(consent))), consent);
	assert.equal(gateReturnTarget(new URLSearchParams('')), '/dashboard');
	assert.equal(gateReturnTarget(new URLSearchParams('return_to=%2F%2Fevil.example')), '/dashboard');
	assert.equal(gateReturnTarget(new URLSearchParams('return_to=%2Fauth%2Fconfirm-age')), '/dashboard');
});

test('a viewer sent to sign in gets the page they asked for back', () => {
	assert.equal(signInUrl('/runs/1?tab=laps'), '/login?return_to=%2Fruns%2F1%3Ftab%3Dlaps');
	assert.equal(signInUrl('/dashboard'), '/login');
	assert.equal(signInUrl('/'), '/login');
});
