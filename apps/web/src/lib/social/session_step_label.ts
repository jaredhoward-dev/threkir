/// The display line for one expanded session step, mobile's
/// `sessionStepLabel` (apps/mobile_android/lib/session_step_label.dart): the
/// side word for a per-side item, then its reps, flow, hold or rest seconds.
/// A rest the engine inserted carries no name and reads as the localized
/// "Rest". `expandSessionSteps` only carries the side and kind; the wording
/// lives here so the plan page, the event page, the share page and the runner
/// read the same.
///
/// The lookup arrives as an argument because `m` lives in a runes module the
/// `tsx --test` runner cannot compile.

import type { MessageKey } from '../i18n/messages';
import type { SessionItemKind, SessionSideOrder, SessionStep } from './session_steps';

export type Translate = (key: MessageKey, params?: Record<string, string | number>) => string;

export function sessionStepName(t: Translate, step: SessionStep): string {
	if (step.side === 'left') return t('session.sideLeft', { name: step.movementName });
	if (step.side === 'right') return t('session.sideRight', { name: step.movementName });
	if (step.kind === 'rest' && step.movementName === '') return t('session.rest');
	return step.movementName;
}

export function sessionStepLabel(t: Translate, step: SessionStep): string {
	const name = sessionStepName(t, step);
	const seconds = step.durationS ?? 0;
	switch (step.kind) {
		case 'reps':
			return t('session.stepReps', { name, reps: step.reps ?? 0 });
		case 'flow':
			return t('session.stepFlow', { name, seconds });
		case 'rest':
			return t('session.stepRest', { name, seconds });
		case 'hold':
			return t('session.stepHold', { name, seconds });
	}
}

/// A movement's amount beside its name on the plan page and in the plan form:
/// "30 s", "8 reps", "30 s each side"; empty while it has none.
export function sessionAmount(
	t: Translate,
	item: { kind: SessionItemKind; durationS: number | null; reps: number | null; perSide: boolean }
): string {
	const n = (item.kind === 'reps' ? item.reps : item.durationS) ?? 0;
	if (n <= 0) return '';
	const amount =
		item.kind === 'reps' ? t('session.amountReps', { n }) : t('session.amountSeconds', { seconds: n });
	return item.perSide && item.kind !== 'rest' ? t('session.amountEachSide', { amount }) : amount;
}

/// A movement's repeats in words under its name on the plan page and the share
/// page: "3 times, 10 s rest · left then right each time". Empty for a
/// movement done once, whose amount already says everything, and for a rest,
/// which is never repeated.
export function sessionRepeatWords(
	t: Translate,
	item: {
		kind: SessionItemKind;
		perSide: boolean;
		repeats: number;
		restS: number | null;
		sideOrder: SessionSideOrder;
	}
): string {
	if (item.kind === 'rest' || item.repeats <= 1) return '';
	const rest = item.restS ?? 0;
	const parts = [
		rest > 0
			? t('session.repeatTimesRest', { n: item.repeats, seconds: rest })
			: t('session.repeatTimes', { n: item.repeats })
	];
	if (item.perSide) {
		parts.push(
			t(item.sideOrder === 'halfway' ? 'session.repeatHalfway' : 'session.repeatAlternate')
		);
	}
	return parts.join(' · ');
}

/// A block's line under its name: its rounds and whichever rests it has.
export function sessionBlockMeta(
	t: Translate,
	block: { rounds: number; restBetweenS: number; restBetweenRoundsS: number }
): string {
	const parts = [t('session.roundCount', { n: block.rounds })];
	if (block.restBetweenS > 0) parts.push(t('session.metaRest', { seconds: block.restBetweenS }));
	if (block.rounds > 1 && block.restBetweenRoundsS > 0) {
		parts.push(t('session.metaRoundRest', { seconds: block.restBetweenRoundsS }));
	}
	return parts.join(' · ');
}
