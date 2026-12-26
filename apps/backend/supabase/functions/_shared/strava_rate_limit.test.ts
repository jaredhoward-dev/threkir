import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { secondsUntil, stravaLimitResetsAt } from './strava_rate_limit.ts';

const NOW = Date.parse('2026-12-26T17:22:30Z');
const NEXT_QUARTER = Date.parse('2026-12-26T17:30:00Z');
const MIDNIGHT = Date.parse('2026-12-27T00:00:00Z');

const overall = (usage: string, limit = '200,2000') => ({
	'X-RateLimit-Limit': limit,
	'X-RateLimit-Usage': usage,
});
const read = (usage: string, limit = '100,1000') => ({
	'X-ReadRateLimit-Limit': limit,
	'X-ReadRateLimit-Usage': usage,
});
const at = (h: Record<string, string>, now = NOW) => stravaLimitResetsAt(new Headers(h), now);

Deno.test('a spent 15-minute limit resets on the next quarter hour', () => {
	assertEquals(at(overall('200,900')), NEXT_QUARTER);
	assertEquals(at({ ...overall('120,900'), ...read('101,900') }), NEXT_QUARTER);
});

Deno.test('a spent daily limit resets at midnight UTC, whichever header says so', () => {
	assertEquals(at(overall('12,2000')), MIDNIGHT);
	assertEquals(at({ ...overall('200,1500'), ...read('100,1001') }), MIDNIGHT);
});

Deno.test('a throttle exactly on a quarter hour waits for the next one', () => {
	assertEquals(at(overall('200,900'), NEXT_QUARTER), NEXT_QUARTER + 15 * 60_000);
	assertEquals(at(overall('1,2000'), MIDNIGHT), MIDNIGHT + 86_400_000);
});

Deno.test('headers that show no spent limit, or cannot be read, are an unknown wait', () => {
	for (
		const h of [
			{},
			overall('10,20'),
			{ 'X-RateLimit-Limit': '200,2000' },
			overall('200'),
			overall('many,2000'),
			overall('200,900', ''),
		] as Array<Record<string, string>>
	) assertEquals(at(h), null, JSON.stringify(h));
});

Deno.test('the wait is whole seconds, rounded up, and never zero once a limit was hit', () => {
	assertEquals(secondsUntil(NEXT_QUARTER, NOW), 450);
	assertEquals(secondsUntil(NOW + 1, NOW), 1);
	assertEquals(secondsUntil(NOW - 5000, NOW), 1);
	assertEquals(secondsUntil(null, NOW), null);
});
