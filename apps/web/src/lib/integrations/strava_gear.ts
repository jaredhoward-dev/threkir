/// Which of the runner's own shoes an activity's Strava gear name means.
///
/// Strava exports a name and nothing else, so this matches on the shoe's name
/// here, or its brand and model, or its brand and name, ignoring case and
/// spacing. A retired pair counts: it is the one an old run was run in. Two
/// pairs under one name are told apart only by one of them still being in use;
/// otherwise the run is left without a shoe rather than given a guess.

export interface ShoeLike {
	id: string;
	kind: string;
	name: string;
	brand: string | null;
	model: string | null;
	retired_at: string | null;
}

function norm(...parts: (string | null)[]): string {
	return parts
		.filter((p): p is string => p !== null)
		.join(' ')
		.normalize('NFKC')
		.toLowerCase()
		.replace(/\s+/g, ' ')
		.trim();
}

export function matchStravaShoe(gearName: string | undefined, gear: readonly ShoeLike[]): string | null {
	const wanted = norm(gearName ?? '');
	if (!wanted) return null;
	const named = gear.filter(
		(g) =>
			g.kind === 'shoe' &&
			[norm(g.name), norm(g.brand, g.model), norm(g.brand, g.name)].includes(wanted),
	);
	if (named.length === 1) return named[0].id;
	const inUse = named.filter((g) => g.retired_at === null);
	return inUse.length === 1 ? inUse[0].id : null;
}
