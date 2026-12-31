/// The words for `session_voice`'s lines, as the phone says them
/// (apps/mobile_android/lib/session_voice_words.dart). The cases in
/// fixtures/session_voice_cases.json hold the two to the same sentences in every
/// language.
///
/// The lookup arrives as an argument because `m` lives in a runes module the
/// `tsx --test` runner cannot compile.

import type { Translate } from './session_step_label';
import type { VoicePart } from './session_voice';

function spokenDuration(t: Translate, seconds: number): string {
	const min = Math.floor(seconds / 60);
	const sec = seconds % 60;
	if (min === 0) return t('session.voice.seconds', { sec });
	const minutes = t('session.voice.minutes', { min });
	return sec === 0 ? minutes : t('session.voice.minutesSeconds', { minutes, sec });
}

function spokenName(t: Translate, name: string, side: 'left' | 'right' | null): string {
	if (side === 'left') return t('session.sideLeft', { name });
	if (side === 'right') return t('session.sideRight', { name });
	return name === '' ? t('session.rest') : name;
}

function partWords(t: Translate, part: VoicePart): string {
	switch (part.say) {
		case 'hold':
			return t('session.run.hold');
		case 'go':
			return t('session.run.go');
		case 'switchSides':
			return t('session.run.switchSides');
		case 'complete':
			return t('session.run.complete');
		case 'summary':
			return t('session.run.summary');
		case 'name':
			return spokenName(t, part.name, part.side);
		case 'next':
			return t('session.voice.next', { step: spokenName(t, part.name, part.side) });
		case 'length':
			return spokenDuration(t, part.seconds);
		case 'round':
			return t('session.run.round', { round: part.n, total: part.total });
		case 'repeat':
			return t('session.run.repeat', { repeat: part.n, total: part.total });
		case 'cue':
			return part.text;
	}
}

export function voiceWords(t: Translate, parts: VoicePart[]): string {
	return parts
		.map((part) => partWords(t, part))
		.reduce((first, second) => t('common.sentencePair', { first, second }));
}
