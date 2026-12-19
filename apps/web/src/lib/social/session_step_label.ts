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
import type { SessionStep } from './session_steps';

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
