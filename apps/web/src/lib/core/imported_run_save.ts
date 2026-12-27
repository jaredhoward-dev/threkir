import { dbError } from './supabase_error';

export interface NearRun {
	started_at: string;
	distance_m: number;
	duration_s: number;
	source: string;
}

/// Which runs the database names before it saves an import, and whether one of
/// them is that run.
export interface NearRunRule {
	toleranceS: number;
	isCopy(run: NearRun, stored: NearRun): boolean;
}

/// The account's run that an import turned out to be.
export interface AlreadyHere {
	alreadyHere: string;
}

type Answer = NearRun & { id: string; outcome: string };

type Measured = { started_at: string; distance_m: number | null };

/// The one of [copies] that is [run]: the closest start, then the closest
/// distance. The first of them can be another lap of the same session.
export function closestRun<T extends Measured>(run: Measured, copies: T[]): T | undefined {
	const off = (r: T) => Math.abs(Date.parse(r.started_at) - Date.parse(run.started_at));
	const far = (r: T) => Math.abs((r.distance_m ?? 0) - (run.distance_m ?? 0));
	return copies.sort((a, b) => off(a) - off(b) || far(a) - far(b))[0];
}

/// Save an imported run unless the account already has it (decisions § 3448):
/// its id, or the id of the run it already is, or null when the database kept
/// no row, or `undefined` from a database older than `save_imported_runs`. `ask` calls that function with
/// the runs already compared.
export async function saveImportedRow(
	run: NearRun,
	rule: NearRunRule,
	ask: (
		seen: string[],
		toleranceS: number,
	) => PromiseLike<{ data: Answer[] | null; error: { code?: string; message: string } | null }>,
): Promise<string | AlreadyHere | null | undefined> {
	const seen: string[] = [];
	for (let asked = 0; asked < 5; asked++) {
		const { data, error } = await ask(seen, rule.toleranceS);
		if (error?.code === 'PGRST202') return undefined;
		if (error) throw dbError(error);
		const [first] = data ?? [];
		if (!first) return null;
		if (first.outcome === 'saved') return first.id;
		const it =
			first.outcome === 'held'
				? first
				: closestRun(run, data!.filter((near) => rule.isCopy(run, near)));
		if (it) return { alreadyHere: it.id };
		seen.push(...data!.map((near) => near.id));
	}
	throw new Error('the runs near this one kept changing');
}
