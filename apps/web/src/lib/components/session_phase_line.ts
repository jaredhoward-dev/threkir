/// The words the session player puts on its phase: what the pill says, which
/// repeat of a movement is on, and what a screen reader hears when the phase
/// changes. In words on every phase, so the pill's colour is never the only
/// thing that tells a hold from a rest or a switch.
///
/// The lookup arrives as an argument because `m` lives in a runes module the
/// `tsx --test` runner cannot compile.

import { formatList } from '../i18n/list_format';
import type { PacingPhase } from '../social/session_pacing';
import type { Translate } from '../social/session_step_label';
import type { SessionStep } from '../social/session_steps';

export type SessionPhaseWord =
	| 'paused'
	| 'ready'
	| 'getReady'
	| 'switchSides'
	| 'rest'
	| 'hold'
	| 'go';

type Step = Pick<SessionStep, 'kind' | 'repeat' | 'repeatCount'>;

/// `phase` is the phase on screen: while paused, the one the pause froze.
export function sessionPhaseWord(step: Step, phase: PacingPhase, paused: boolean): SessionPhaseWord {
	if (paused) return 'paused';
	if (phase === 'waiting') return 'ready';
	if (phase === 'lead_in') return 'getReady';
	if (phase === 'switching') return 'switchSides';
	if (step.kind === 'rest') return 'rest';
	return step.kind === 'hold' ? 'hold' : 'go';
}

export function sessionPhaseLabel(t: Translate, word: SessionPhaseWord): string {
	return word === 'rest' ? t('session.rest') : t(`session.run.${word}`);
}

/// "Repeat 2 of 3" for a movement done more than once, else ''. A rest between
/// two repeats carries the repeat it follows.
export function sessionRepeatLine(t: Translate, step: Step): string {
	return step.repeatCount > 1
		? t('session.run.repeat', { repeat: step.repeat, total: step.repeatCount })
		: '';
}

/// What the player's status region says, once per change. The countdowns
/// before a step are always said. Inside a movement with repeats nothing asks
/// for a tap and focus never moves, so each hold and rest is said too, with
/// its repeat; a movement done once starts on Start and stays as quiet as it
/// was (decisions § 736).
export function sessionPhaseStatus(t: Translate, step: Step | null, phase: PacingPhase | null): string {
	if (!step || phase === null) return '';
	const counting = phase === 'lead_in' || phase === 'switching';
	if (!counting && !(phase === 'running' && step.repeatCount > 1)) return '';
	return formatList(
		[sessionPhaseLabel(t, sessionPhaseWord(step, phase, false)), sessionRepeatLine(t, step)].filter(Boolean),
		'plain',
	);
}
