/// Which of a race's runners the viewer may see by name, kept between board
/// refreshes: asking costs two follow-edge probes per hundred runners, so a
/// board read every few seconds asks only about the runners it has not asked
/// about yet (decisions § 3482).
///
/// An answer that failed is never kept: the runner stays behind the handle and
/// the next refresh asks again.

/// How long an answer stands on a page that is never left. Coming back to the
/// tab forgets them all, which covers a follow made in another one.
export const RACE_NAMES_FOR_MS = 5 * 60_000;

export interface RaceNamesRead {
	/// The runners revealed, with their display names; one left out is not.
	names: ReadonlyMap<string, string | null>;
	complete: boolean;
}

export class RaceNames {
	readonly #read: (viewerId: string | null, ids: string[]) => Promise<RaceNamesRead>;
	readonly #now: () => number;
	#viewer: string | null = null;
	#since = 0;
	#turn = 0;
	#held = new Map<string, { revealed: boolean; name: string | null }>();

	constructor(
		read: (viewerId: string | null, ids: string[]) => Promise<RaceNamesRead>,
		now: () => number = Date.now
	) {
		this.#read = read;
		this.#now = now;
	}

	forget(): void {
		this.#turn++;
		this.#held = new Map();
		this.#since = this.#now();
	}

	async revealed(viewerId: string | null, ids: Iterable<string>): Promise<Map<string, string | null>> {
		if (viewerId !== this.#viewer || this.#now() - this.#since >= RACE_NAMES_FOR_MS) {
			this.#viewer = viewerId;
			this.forget();
		}
		const wanted = [...new Set(ids)];
		const held = this.#held;
		const missing = wanted.filter((id) => !held.has(id));
		const out = new Map<string, string | null>();
		if (missing.length > 0) {
			const turn = this.#turn;
			const answer = await this.#read(viewerId, missing);
			for (const id of missing) {
				const revealed = answer.names.has(id);
				const name = answer.names.get(id) ?? null;
				if (revealed) out.set(id, name);
				if (answer.complete && turn === this.#turn) held.set(id, { revealed, name });
			}
		}
		for (const id of wanted) {
			const known = held.get(id);
			if (known?.revealed) out.set(id, known.name);
		}
		return out;
	}
}
