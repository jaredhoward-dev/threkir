import type { SessionStartMode } from '#lib/races/course_gates.ts';
import type { RaceSessionStatus } from '#lib/types.ts';
import type { RegistrationState } from '#lib/social/paid_registration.ts';
import type { WaitlistOfferState } from '#lib/social/event_waitlist_offer.ts';

export const RACE_ARM_LEAD_MS = 2 * 60 * 60 * 1000;
export const RACE_ARM_AFTER_MS = 2 * 60 * 60 * 1000;

export type RaceControl = 'arm' | 'go';

/// The race director's next control while it is the thing to do, and so the
/// event page's one filled button: Fire GO while a host-started race is
/// armed, Arm race around the start of the occurrence on screen. Null for
/// everyone else and at any other time. Ending a race is never it. The phone
/// decides the same way in `event_detail_screen.dart` (`_racePrimary`).
export function raceDirectorPrimary(input: {
	isRaceDirector: boolean;
	athletic: boolean;
	startMode: SessionStartMode;
	status: RaceSessionStatus | null;
	instanceStart: string | null;
	calledOff: boolean;
	nowMs: number;
}): RaceControl | null {
	if (!input.isRaceDirector || !input.athletic || input.startMode !== 'host_go') return null;
	if (input.status === 'armed') return 'go';
	if (input.instanceStart == null || input.calledOff) return null;
	if (input.status !== null && input.status !== 'cancelled') return null;
	const startMs = new Date(input.instanceStart).getTime();
	if (!Number.isFinite(startMs)) return null;
	return input.nowMs >= startMs - RACE_ARM_LEAD_MS && input.nowMs < startMs + RACE_ARM_AFTER_MS ? 'arm' : null;
}

/// Whether a paid event's register box is drawing its Register, Claim or
/// sign-in button, in the order the page's branches take.
export function registerButtonDrawn(input: {
	signedIn: boolean;
	state: RegistrationState | 'unknown' | null;
	offer: WaitlistOfferState['kind'];
}): boolean {
	if (!input.signedIn) return true;
	if (input.state === 'unknown' || input.state === 'already_registered') return false;
	if (input.offer === 'offered') return true;
	return input.state !== 'sold_out' && input.state !== 'sales_closed';
}
