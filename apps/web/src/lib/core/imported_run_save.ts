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

type Answer = NearRun & { id: string; outcome: string };

/// Save an imported run unless the account already has it (decisions § 3448):
/// its id, or null when the database kept no row, or `undefined` from a
/// database older than `save_imported_runs`. `ask` calls that function with
/// the runs already compared.
export async function saveImportedRow(
	run: NearRun,
	rule: NearRunRule,
	ask: (
		seen: string[],
		toleranceS: number,
	) => PromiseLike<{ data: Answer[] | null; error: { code?: string; message: string } | null }>,
): Promise<string | null | undefined> {
	const seen: string[] = [];
	for (let asked = 0; asked < 5; asked++) {
		const { data, error } = await ask(seen, rule.toleranceS);
		if (error?.code === 'PGRST202') return undefined;
		if (error) throw dbError(error);
		const [first] = data ?? [];
		if (!first) return null;
		if (first.outcome === 'saved') return first.id;
		if (first.outcome === 'held' || data!.some((near) => rule.isCopy(run, near))) return 'already_here';
		seen.push(...data!.map((near) => near.id));
	}
	throw new Error('the runs near this one kept changing');
}
