/// The server's clock as this page knows it, so that a settings change can be
/// dated on one clock whatever this device's own says (decisions
/// § NUM-SETTINGS). Mirrors `SettingsClock` in
/// `packages/api_client/lib/src/settings_clock.dart`.
///
/// A reading lies between the moment it was asked for and the moment it came
/// back, which bounds the difference between the two clocks from both sides.
/// The lower bound is the one used: a change is never dated later than it was
/// made, so nothing it loses to was made before it by more than one answer's
/// travel time. The best lower bound is kept until a reading contradicts it,
/// which means this device's clock was moved.
export class SettingsClock {
	private ahead: number | null = null;

	/// The server answered `clockUs` (microseconds) to a request that left at
	/// `sentMs` and whose answer arrived at `receivedMs` on this device's clock.
	heard(clockUs: unknown, sentMs: number, receivedMs: number): void {
		if (typeof clockUs !== 'number' || !Number.isFinite(clockUs) || receivedMs < sentMs) return;
		const atLeast = Math.floor(clockUs - receivedMs * 1000);
		const atMost = clockUs - sentMs * 1000;
		this.ahead = this.ahead === null || atMost < this.ahead ? atLeast : Math.max(this.ahead, atLeast);
	}

	/// The server's time, in microseconds, when this device's clock read `ms`,
	/// or null before the server has answered once.
	at(ms: number): number | null {
		return this.ahead === null ? null : Math.max(0, ms * 1000 + this.ahead);
	}
}
