/// The server's clock as this page knows it, so that a settings change can be
/// dated on one clock whatever this device's own says (decisions § 3695).
/// Mirrors `SettingsClock` in `packages/api_client/lib/src/settings_clock.dart`.
///
/// A reading lies between the moment it was asked for and the moment it came
/// back, which bounds the difference between the two clocks from both sides.
/// Every reading narrows the bounds, and one that contradicts them means this
/// device's clock was moved, so it replaces them. The middle is the one used.
export interface ClockState {
	least: number;
	most: number;
	heard: number;
}

/// Bounds further apart than this are worth another reading.
export const CLOCK_WIDE_US = 2_000_000;

/// How far two differences may be apart and still say nobody moved the clock.
export const CLOCK_SAME_US = 30_000_000;

export class SettingsClock {
	private known: ClockState | null = null;

	/// The server answered `clockUs` (microseconds) to a request that left at
	/// `sentMs` and whose answer arrived at `receivedMs` on this device's clock.
	hear(clockUs: unknown, sentMs: number, receivedMs: number): void {
		if (typeof clockUs !== 'number' || !Number.isFinite(clockUs) || receivedMs < sentMs) return;
		let least = Math.floor(clockUs - receivedMs * 1000);
		let most = Math.ceil(clockUs - sentMs * 1000);
		if (this.known && least <= this.known.most && most >= this.known.least) {
			least = Math.max(least, this.known.least);
			most = Math.min(most, this.known.most);
		}
		this.known = { least, most, heard: Math.floor(clockUs) };
	}

	/// What to keep for the next page, and what an earlier one kept.
	get state(): ClockState | null {
		return this.known;
	}

	restore(kept: unknown): void {
		const k = kept as Partial<ClockState> | null;
		if (this.known || !k) return;
		const { least, most, heard } = k;
		if (![least, most, heard].every(Number.isFinite)) return;
		this.known = { least, most, heard } as ClockState;
	}

	/// How far the server's clock is ahead of this device's, in microseconds.
	get ahead(): number | null {
		return this.known && Math.floor((this.known.least + this.known.most) / 2);
	}

	get wide(): boolean {
		return this.known === null || this.known.most - this.known.least > CLOCK_WIDE_US;
	}

	/// The server's time, in microseconds, when this device's clock read `ms`,
	/// or null before the server has answered once.
	at(ms: number): number | null {
		return this.ahead === null ? null : Math.max(0, Math.round(ms * 1000) + this.ahead);
	}
}
