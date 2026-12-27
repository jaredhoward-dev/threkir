import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { stravaClient } from './strava_client.ts';

const read = (vars: Record<string, string>) => stravaClient((name) => vars[name]);

Deno.test('both credentials set is a client', () => {
	assertEquals(read({ STRAVA_CLIENT_ID: '1', STRAVA_CLIENT_SECRET: 'fake' }), { id: '1', secret: 'fake' });
});

Deno.test('either credential unset or blank is no client', () => {
	for (
		const vars of [
			{},
			{ STRAVA_CLIENT_ID: '1' },
			{ STRAVA_CLIENT_SECRET: 'fake' },
			{ STRAVA_CLIENT_ID: ' ', STRAVA_CLIENT_SECRET: 'fake' },
			{ STRAVA_CLIENT_ID: '1', STRAVA_CLIENT_SECRET: '' },
		] as Array<Record<string, string>>
	) assertEquals(read(vars), null, Object.keys(vars).join());
});
