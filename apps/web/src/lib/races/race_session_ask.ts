import { dbError } from '../core/supabase_error.ts';

/// Creating a scheduled or self-timed race's session, and remembering the
/// occurrences it could not be asked for: a session read that finds no row for
/// one of them has not learned that the race is not open yet (decisions
/// § 3452 on the phone, § 3459 here).
export class RaceSessionAsks {
	readonly #rpc: (eventId: string, instanceStart: string) => PromiseLike<{ data: unknown; error: unknown }>;
	readonly #owed = new Set<string>();

	constructor(rpc: (eventId: string, instanceStart: string) => PromiseLike<{ data: unknown; error: unknown }>) {
		this.#rpc = rpc;
	}

	/// True when the race has its session. Throws when the server did not say.
	async ask(eventId: string, instanceStart: string): Promise<boolean> {
		const key = `${eventId}|${instanceStart}`;
		this.#owed.add(key);
		const { data, error } = await this.#rpc(eventId, instanceStart);
		// 23514 not an occurrence, 42501 a signed-out reader: the server's
		// answer, which asking again would not change.
		const code = (error as { code?: unknown } | null)?.code;
		if (error && code !== '23514' && code !== '42501') throw dbError(error);
		this.#owed.delete(key);
		return !error && data === true;
	}

	/// For a read that found no row: asks again if the ask is still owed. True
	/// when there is now a row to read; throws when it fails again.
	async askIfOwed(eventId: string, instanceStart: string): Promise<boolean> {
		return this.#owed.has(`${eventId}|${instanceStart}`) && (await this.ask(eventId, instanceStart));
	}
}
