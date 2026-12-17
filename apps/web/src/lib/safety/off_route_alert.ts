/// Off-route → auto-notify-contact escalation (docs/features/safety.md,
/// persona-woman). The overdue-escalation net only fires on telemetry
/// *silence*; this is the complementary trigger for a runner who is still
/// moving and still pinging but has left — and stayed off — their planned
/// route. It decides WHEN a sustained off-route condition should escalate to
/// the runner's trusted contacts (the `escalate_run_off_route` RPC →
/// `safety_email` / `safety_sms` jobs), and keeps asking until the server has
/// answered.
///
/// Pure + stateful (no clock, no I/O): the caller feeds it one
/// `OffRouteReading` per recorder snapshot plus a `nowMs`, and tells it how
/// each send ended. TS↔Dart parity pair with
/// `apps/mobile_android/lib/off_route_alert.dart` — keep in lockstep.
///
/// Recording is mobile-only, so the *trigger surface* lives on the Flutter run
/// screen; this is the twinned decision logic (decisions §24 — the pure core
/// is canonical, the wiring is the platform-additive surface).

import { isTruthyFlagValue } from '../core/env_flag';

/// How far off the planned route (metres) the runner must be for the alert
/// clock to run. Deliberately larger than the 40 m off-route *banner*
/// threshold (`ON_ROUTE_M` in the route model): the banner is a gentle
/// "you've drifted" nudge, this is the stronger "genuinely off course" signal
/// that justifies pinging a contact.
export const OFF_ROUTE_ALERT_DISTANCE_M = 75;

/// How long (ms) the runner must stay continuously beyond the distance
/// threshold before the alert is due. Debounce: a single GPS spike or a brief
/// corner-cut dips back under the threshold and resets the clock, so only a
/// sustained departure escalates.
export const OFF_ROUTE_ALERT_SUSTAIN_MS = 90 * 1000;

/// How old (ms) the recording's latest position fix may be and still vouch
/// for where the runner is. Past it the off-route distance is a memory of the
/// last fix, repeated on every tick, and the clock stops rather than count a
/// runner in a tunnel as ninety seconds off course.
export const OFF_ROUTE_ALERT_FRESH_MS = 15 * 1000;

/// Waits (ms) before each retry of an alert the server never answered; the
/// last one repeats.
export const OFF_ROUTE_ALERT_RETRY_MS: readonly number[] = [15_000, 30_000, 60_000, 120_000];

/// What the escalation reads about the runner at one snapshot. `joined` and
/// `offRouteM` are the route model's (`RouteProgress` in `route_follow`), so
/// there is one answer to "on the route?" across the app.
export interface OffRouteReading {
	/// The runner has reached the route line this recording. Until then they
	/// are on the way to it, however far off, and nothing is armed.
	joined: boolean;
	/// Distance off the line, from the fixes the recording trusts for
	/// position. Null when it is not known.
	offRouteM: number | null;
	/// When the recording last took a position fix, epoch ms. Null before the
	/// first.
	fixAtMs: number | null;
	/// The recording is paused: a break, not a departure.
	paused: boolean;
}

/// Sustained-off-route escalation for one recording.
///
/// `update` returns true each time an alert should be sent NOW: first when
/// the runner, having joined the route, has stayed beyond the threshold for
/// the sustain window on fresh fixes while unpaused, and again after each
/// `sendFailed` once its wait has passed. `sendAnswered` ends it for the run
/// (the server stamps `metadata.safety_escalated_at` and answers every later
/// call false), whatever the answer was. Nothing is spent before then: an
/// alert that never reached the server is still owed.
///
/// A due alert is withdrawn only by a fresh fix back on the route. A pause, a
/// lost signal or an unknown distance stops the clock from running but does
/// not call off an alert already owed, since each is also what trouble looks
/// like.
export class OffRouteEscalation {
	private sinceMs: number | null = null;
	private owed = false;
	private inFlight = false;
	private done = false;
	private failures = 0;
	private nextAttemptMs: number | null = null;

	constructor(
		private readonly thresholdM: number = OFF_ROUTE_ALERT_DISTANCE_M,
		private readonly sustainMs: number = OFF_ROUTE_ALERT_SUSTAIN_MS,
		private readonly freshMs: number = OFF_ROUTE_ALERT_FRESH_MS,
	) {}

	/// The server has answered; nothing more is sent this run.
	get answered(): boolean {
		return this.done;
	}

	/// An alert is owed and has not been answered yet.
	get due(): boolean {
		return this.owed && !this.done;
	}

	update(reading: OffRouteReading | null, nowMs: number): boolean {
		if (this.done) return false;
		this.observe(reading, nowMs);
		if (!this.owed || this.inFlight) return false;
		const next = this.nextAttemptMs;
		// A wait is measured forwards; a clock stepped back past the failure it
		// was counted from would otherwise hold the retry for the whole step.
		if (next != null && nowMs < next && nowMs >= next - this.lastWaitMs()) return false;
		this.inFlight = true;
		return true;
	}

	/// The send reached the server and it answered, yes or no.
	sendAnswered(): void {
		this.inFlight = false;
		this.done = true;
	}

	/// The send never got an answer (no network, a timeout, a 5xx).
	sendFailed(nowMs: number): void {
		this.inFlight = false;
		this.failures += 1;
		this.nextAttemptMs = nowMs + this.lastWaitMs();
	}

	/// Stop the sustain clock without a reading, while an alert could not be
	/// delivered anyway (no live share for the contact to open).
	interrupt(): void {
		this.sinceMs = null;
	}

	reset(): void {
		this.sinceMs = null;
		this.owed = false;
		this.inFlight = false;
		this.done = false;
		this.failures = 0;
		this.nextAttemptMs = null;
	}

	private lastWaitMs(): number {
		const i = Math.min(Math.max(this.failures, 1), OFF_ROUTE_ALERT_RETRY_MS.length) - 1;
		return OFF_ROUTE_ALERT_RETRY_MS[i];
	}

	private observe(reading: OffRouteReading | null, nowMs: number): void {
		if (reading == null || !reading.joined || reading.paused) {
			this.sinceMs = null;
			return;
		}
		const fixAtMs = reading.fixAtMs;
		const ageMs = fixAtMs == null ? NaN : nowMs - fixAtMs;
		// NaN fails both comparisons, so a missing or non-finite fix time is
		// never fresh. Nor is one stamped after `nowMs`: the clock stepped back.
		if (!(ageMs >= 0 && ageMs <= this.freshMs)) {
			this.sinceMs = null;
			return;
		}
		const offM = reading.offRouteM;
		// A non-finite distance is the SAME epistemic state as null — we do not
		// know how far off route the runner is — and must be read that way
		// rather than fall through the `<=` comparison, which every non-finite
		// value fails.
		if (offM == null || !Number.isFinite(offM)) {
			this.sinceMs = null;
			return;
		}
		if (offM <= this.thresholdM) {
			this.sinceMs = null;
			this.owed = false;
			this.failures = 0;
			this.nextAttemptMs = null;
			return;
		}
		// Beyond the threshold. Start the clock on the first such reading, and
		// re-anchor it whenever the wall clock steps BACKWARDS (an NTP
		// correction, a manual clock change): across a clock jump we cannot say
		// how long the departure has lasted.
		if (this.sinceMs == null || nowMs < this.sinceMs) {
			this.sinceMs = nowMs;
			return;
		}
		if (nowMs - this.sinceMs >= this.sustainMs) this.owed = true;
	}
}

/// Pure parse of the off-route-escalation deploy flag, delegating to the one
/// canonical `isTruthyFlagValue` so the accepted-affirmative set is a single
/// contract across every gate on both platforms (decisions § 709).
/// Fail-closed: the whole off-route auto-notify path stays unreachable until
/// owner + CISO + counsel sign-off flips the flag at deploy time. The web env
/// binding lives in `off_route_flag.ts`; the mobile binding reads dotenv.
export function offRouteEscalationEnabled(raw: string | null | undefined): boolean {
	return isTruthyFlagValue(raw);
}
