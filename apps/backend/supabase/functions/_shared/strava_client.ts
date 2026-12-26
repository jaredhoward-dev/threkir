// This deployment's Strava application credentials, or null when either is
// unset. Without them Strava answers 400 to an exchange and a refresh alike,
// which reads as a rejected code or a dead grant when the fault is ours, so a
// caller asks here first (decisions § 3349).

export interface StravaClient {
	id: string;
	secret: string;
}

export function stravaClient(
	env: (name: string) => string | undefined = (name) => Deno.env.get(name),
): StravaClient | null {
	const id = env('STRAVA_CLIENT_ID')?.trim();
	const secret = env('STRAVA_CLIENT_SECRET')?.trim();
	return id && secret ? { id, secret } : null;
}
