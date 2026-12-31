import { untrack } from 'svelte';
import { currentLocale, m } from '#lib/i18n/store.svelte.ts';
import { spokenUnits } from '#lib/i18n/spoken_units.ts';
import { auth } from '#lib/stores/auth.svelte.ts';
import type { PacingState } from './session_pacing.ts';
import type { SessionStep } from './session_steps.ts';
import { SessionSpeaker, type SpeechProblem } from './session_speaker.ts';
import { sessionVoice, type VoiceMemory } from './session_voice.ts';
import { readSessionVoice, writeSessionVoice } from './session_voice_choice.ts';
import { voiceWords } from './session_voice_words.ts';

export interface VoiceMoment {
	/** What is being played; another one is followed from its own beginning. */
	leg: object;
	/** One movement again from the summary, not the session. */
	catchUp: boolean;
	steps: SessionStep[];
	pacing: PacingState;
	remainingS: number | null;
}

/// The follow-along player's voice: off until the runner turns it on. It
/// follows the player's state and nothing in the player waits for it. Created
/// while a component initialises; `read` answers null while there is nothing
/// to follow.
export class SessionVoice {
	on = $state(false);
	problem = $state<SpeechProblem | null>(null);
	/// Heard, or about to be. The player's live region is quiet while this
	/// holds, because the voice says the same phase and repeat aloud.
	audible = $derived(this.on && this.problem === null);

	#read: () => VoiceMoment | null;
	#memory: VoiceMemory | null = null;
	#leg: object | null = null;
	#userId = untrack(() => auth.user?.id ?? null);
	#supported =
		typeof speechSynthesis !== 'undefined' && typeof SpeechSynthesisUtterance !== 'undefined';
	#speaker = new SessionSpeaker({
		engine: this.#supported ? speechSynthesis : null,
		utterance: (text) => new SpeechSynthesisUtterance(text),
		now: () => performance.now(),
		setTimer: (run, ms) => window.setTimeout(run, ms),
		clearTimer: (id) => window.clearTimeout(id),
		onProblem: (problem) => this.#onProblem(problem)
	});

	constructor(read: () => VoiceMoment | null) {
		this.#read = read;
		this.on = this.#supported && readSessionVoice(this.#userId);
		$effect(() => {
			if (!this.on) return;
			const moment = read();
			untrack(() => this.#follow(moment));
		});
		$effect(() => {
			const leave = () => this.#speaker.stop();
			window.addEventListener('pagehide', leave);
			return () => {
				window.removeEventListener('pagehide', leave);
				this.#speaker.close();
			};
		});
	}

	toggle = (): void => {
		if (this.on) {
			this.on = false;
			this.problem = null;
			this.#speaker.stop();
			writeSessionVoice(this.#userId, false);
			return;
		}
		if (!this.#supported) {
			this.problem = 'unsupported';
			return;
		}
		this.problem = null;
		this.#memory = null;
		this.on = true;
		writeSessionVoice(this.#userId, true);
		// Said inside the tap: some browsers speak only from one.
		this.#follow(untrack(this.#read));
	};

	/// What is due now, for a moment gone before the next effect.
	catchLine(): void {
		if (this.on) this.#follow(untrack(this.#read));
	}

	stop(): void {
		this.#speaker.stop();
	}

	#onProblem(problem: SpeechProblem | null): void {
		this.problem = problem;
		if (problem === 'blocked') this.on = false;
	}

	#follow(moment: VoiceMoment | null): void {
		try {
			if (!moment) return;
			const { leg, catchUp, steps, pacing, remainingS } = moment;
			if (leg !== this.#leg) this.#memory = null;
			this.#leg = leg;
			const joined = this.#memory === null;
			const { memory, lines } = sessionVoice(this.#memory, steps, pacing, remainingS, catchUp);
			this.#memory = memory;
			const lang = currentLocale();
			for (const line of lines) {
				if ('count' in line) {
					this.#speaker.count(line.count, lang);
					continue;
				}
				// Turned on part-way through a step, its full length is not what is left.
				const partWay = joined && remainingS !== steps[pacing.index]?.durationS;
				const parts = partWay && memory.phase === 'running'
					? line.parts.filter((part) => part.say !== 'length')
					: line.parts;
				this.#speaker.line(spokenUnits(voiceWords(m, parts), lang), lang);
			}
		} catch (e) {
			// L4 auxiliary: a voice that fails must never stop the workout.
			console.error('session voice failed', e);
		}
	}
}
