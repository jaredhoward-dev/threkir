/// Orders the water tracker's taps against the server's replies (decisions
/// § 3121). Each tap is shown at once and sent as a change; a reply is shown
/// only when it answers the newest tap on the day still in view, and a failed
/// tap takes back only its own change, unless a newer reply already showed a
/// total that never included it.
export class WaterWrites {
	private sent = 0;
	private applied = 0;

	begin(): number {
		return ++this.sent;
	}

	/// What to show once write `id` for `day` returned `total`, or null to
	/// leave the count alone.
	answered(id: number, day: string, viewDay: string, total: number): number | null {
		if (day !== viewDay || id !== this.sent) return null;
		this.applied = id;
		return total;
	}

	/// What to show once write `id` for `day` (a change of `deltaMl`) failed,
	/// or null to leave the count alone.
	failed(id: number, day: string, viewDay: string, shown: number | null, deltaMl: number): number | null {
		if (day !== viewDay || shown === null || this.applied > id) return null;
		return Math.max(0, shown - deltaMl);
	}
}
