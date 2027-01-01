/// Says one line at a time through the browser's own speech. No timer waits
/// for it and nothing here throws: what goes wrong is reported as a
/// `SpeechProblem` for the control to show (decisions § 3670).

export type SpeechProblem =
	| 'unsupported'
	/** No voice for the language on this device. */
	| 'no_voice'
	/** The browser wants a tap before it speaks. */
	| 'blocked'
	| 'failed';

export type SpeechEngine = Pick<
	SpeechSynthesis,
	'speak' | 'cancel' | 'resume' | 'getVoices' | 'addEventListener' | 'removeEventListener'
>;

export interface SpeakerDeps {
	/** null where the browser has none. */
	engine: SpeechEngine | null;
	utterance: (text: string) => SpeechSynthesisUtterance;
	now: () => number;
	setTimer: (run: () => void, ms: number) => number;
	clearTimer: (id: number) => void;
	onProblem: (problem: SpeechProblem | null) => void;
}

/** A number still waiting this long after its second began is not said. */
export const COUNT_FRESH_MS = 800;
/** Voices load late, and an engine can take a line and say nothing. */
export const SILENCE_MS = 4000;

/// How long a line is given to end before the voice counts as free again, as
/// the phone's `SpeechQueue.budgetFor`: some browsers lose the end of a line,
/// and every count after it would wait for it.
export const budgetMs = (text: string) => 4000 + 150 * text.length;

const tagOf = (tag: string) => tag.toLowerCase().replaceAll('_', '-');

/// The region the phone asks its engine for (`ttsLanguageTag`).
const REGION: Record<string, string> = {
	en: 'en-us',
	de: 'de-de',
	fr: 'fr-fr',
	es: 'es-es',
	ja: 'ja-jp'
};

// macOS lists its novelty and robotic voices ("Albert", "Eddy (French
// (France))", "Jacques") among the plain ones, in alphabetical order. The two
// languages whose plain voice cannot be told by its name are named here.
const PLAIN = new Set(['Samantha', 'Thomas']);

function preference(voice: SpeechSynthesisVoice, region: string): number {
	return (
		(tagOf(voice.lang) === region ? 8 : 0) +
		(voice.default ? 4 : 0) +
		(PLAIN.has(voice.name) ? 2 : 0) +
		(voice.name.includes('(') ? 0 : 1)
	);
}

/// The voice for `lang` among those on this device, else null. A voice the
/// browser fetches over the network is never picked: the line holds what the
/// runner typed, and it would be sent to whoever runs that voice.
export function pickVoice(
	voices: readonly SpeechSynthesisVoice[],
	lang: string
): SpeechSynthesisVoice | null {
	const want = tagOf(lang);
	const region = REGION[want] ?? want;
	const base = want.split('-')[0];
	let best: SpeechSynthesisVoice | null = null;
	for (const voice of voices) {
		if (!voice.localService || tagOf(voice.lang).split('-')[0] !== base) continue;
		if (!best || preference(voice, region) > preference(best, region)) best = voice;
	}
	return best;
}

export class SessionSpeaker {
	#deps: SpeakerDeps;
	#speaking: SpeechSynthesisUtterance | null = null;
	#busyUntil = 0;
	#count: { text: string; lang: string; until: number } | null = null;
	/** The line waiting for the browser to load its voices. */
	#held: { text: string; lang: string } | null = null;
	#silence: number | null = null;

	constructor(deps: SpeakerDeps) {
		this.#deps = deps;
		this.#attempt(() => deps.engine?.addEventListener('voiceschanged', this.#onVoices));
	}

	/// Replaces whatever is being said.
	line(text: string, lang: string): void {
		this.#attempt(() => {
			this.#count = null;
			this.#held = null;
			this.#cut();
			this.#say(text, lang);
		});
	}

	/// Waits for the line before it, and is dropped once its second has gone.
	count(n: number, lang: string): void {
		this.#attempt(() => {
			if (this.#held) return;
			if (this.#speaking && this.#deps.now() < this.#busyUntil) {
				this.#count = { text: String(n), lang, until: this.#deps.now() + COUNT_FRESH_MS };
			} else {
				this.#cut();
				this.#say(String(n), lang);
			}
		});
	}

	stop(): void {
		this.#attempt(() => {
			this.#count = null;
			this.#held = null;
			this.#quiet();
			this.#cut();
		});
	}

	close(): void {
		this.stop();
		this.#attempt(() => this.#deps.engine?.removeEventListener('voiceschanged', this.#onVoices));
	}

	// Speech belongs to the browser, not the page: an utterance of ours left
	// in it would be said over whatever comes next.
	#cut(): void {
		if (!this.#speaking) return;
		this.#speaking = null;
		this.#deps.engine?.cancel();
	}

	#say(text: string, lang: string): void {
		const { engine } = this.#deps;
		if (!engine) {
			this.#deps.onProblem('unsupported');
			return;
		}
		const voices = engine.getVoices();
		if (voices.length === 0) {
			this.#held = { text, lang };
			this.#listen();
			return;
		}
		const voice = pickVoice(voices, lang);
		if (!voice) {
			this.#quiet();
			this.#deps.onProblem('no_voice');
			return;
		}
		const utterance = this.#deps.utterance(text);
		utterance.voice = voice;
		utterance.lang = voice.lang;
		utterance.onstart = () => {
			if (this.#speaking === utterance) this.#heard();
		};
		utterance.onend = () => this.#ended(utterance, null);
		utterance.onerror = (e) => this.#ended(utterance, e.error);
		this.#speaking = utterance;
		this.#busyUntil = this.#deps.now() + budgetMs(text);
		this.#listen();
		// A queue another page paused stays paused.
		engine.resume();
		engine.speak(utterance);
	}

	#ended(utterance: SpeechSynthesisUtterance, error: string | null): void {
		if (this.#speaking !== utterance) return;
		this.#speaking = null;
		if (error !== null && error !== 'interrupted' && error !== 'canceled') {
			this.#count = null;
			this.#quiet();
			this.#deps.onProblem(
				error === 'not-allowed'
					? 'blocked'
					: error === 'voice-unavailable' || error === 'language-unavailable'
						? 'no_voice'
						: 'failed'
			);
			return;
		}
		// Some browsers report the end of a line and never its start.
		if (error === null) this.#heard();
		const count = this.#count;
		this.#count = null;
		if (count && this.#deps.now() <= count.until) {
			this.#attempt(() => this.#say(count.text, count.lang));
		}
	}

	#onVoices = (): void => {
		this.#attempt(() => {
			const held = this.#held;
			if (!held || this.#deps.engine?.getVoices().length === 0) return;
			this.#held = null;
			this.#say(held.text, held.lang);
		});
	};

	// Runs from the first line nothing was heard of, not from the latest: each
	// line replaces the one before, so a silent engine would never be caught.
	#listen(): void {
		if (this.#silence !== null) return;
		this.#silence = this.#deps.setTimer(() => {
			this.#silence = null;
			const noVoices = this.#held !== null;
			this.#held = null;
			this.#deps.onProblem(noVoices ? 'no_voice' : 'failed');
		}, SILENCE_MS);
	}

	#heard(): void {
		this.#quiet();
		this.#deps.onProblem(null);
	}

	#quiet(): void {
		if (this.#silence === null) return;
		this.#deps.clearTimer(this.#silence);
		this.#silence = null;
	}

	#attempt(run: () => void): void {
		try {
			run();
		} catch (e) {
			console.warn('session voice failed', e);
			this.#deps.onProblem('failed');
		}
	}
}
