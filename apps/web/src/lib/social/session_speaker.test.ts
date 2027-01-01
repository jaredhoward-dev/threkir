import { test } from 'node:test';
import assert from 'node:assert/strict';

import { SUPPORTED_LOCALES } from '../i18n/locale';
import {
	COUNT_FRESH_MS,
	SILENCE_MS,
	SessionSpeaker,
	budgetMs,
	pickVoice,
	type SpeechProblem
} from './session_speaker';

type Voice = SpeechSynthesisVoice;
const voice = (name: string, lang: string, over: Partial<Voice> = {}): Voice => ({
	name, lang, voiceURI: name, default: false, localService: true, ...over
});

/// The browser's speech, spoken by hand: `start` and `end` stand in for it.
class FakeEngine {
	voices: Voice[] = [voice('Anna', 'en-US')];
	queue: SpeechSynthesisUtterance[] = [];
	spoken: string[] = [];
	cancels = 0;
	broken = false;
	listeners = new Set<() => void>();
	getVoices = () => this.voices;
	resume = () => {};
	speak = (u: SpeechSynthesisUtterance) => {
		if (this.broken) throw new Error('no engine');
		this.queue.push(u);
		this.spoken.push(u.text);
	};
	cancel = () => {
		this.cancels++;
		for (const u of this.queue.splice(0)) this.#fire(u, 'interrupted');
	};
	addEventListener = (_: string, run: unknown) => this.listeners.add(run as () => void);
	removeEventListener = (_: string, run: unknown) => this.listeners.delete(run as () => void);
	start = () => this.queue[0].onstart?.({} as SpeechSynthesisEvent);
	end = () => this.queue.shift()?.onend?.({} as SpeechSynthesisEvent);
	fail = (error: string) => this.#fire(this.queue.shift() as SpeechSynthesisUtterance, error);
	load = (voices: Voice[]) => {
		this.voices = voices;
		for (const run of this.listeners) run();
	};
	#fire(u: SpeechSynthesisUtterance, error: string) {
		u.onerror?.({ error } as SpeechSynthesisErrorEvent);
	}
}

function setUp(engine: FakeEngine | null = new FakeEngine()) {
	const problems: (SpeechProblem | null)[] = [];
	const clock = { now: 0, timers: new Map<number, { at: number; run: () => void }>(), id: 0 };
	const speaker = new SessionSpeaker({
		engine: engine as never,
		utterance: (text) => ({ text }) as SpeechSynthesisUtterance,
		now: () => clock.now,
		setTimer: (run, ms) => {
			clock.timers.set(++clock.id, { at: clock.now + ms, run });
			return clock.id;
		},
		clearTimer: (id) => clock.timers.delete(id),
		onProblem: (p) => problems.push(p)
	});
	const wait = (ms: number) => {
		clock.now += ms;
		for (const [id, t] of [...clock.timers]) {
			if (t.at > clock.now) continue;
			clock.timers.delete(id);
			t.run();
		}
	};
	return { speaker, problems, wait, engine: engine as FakeEngine };
}

test('a voice is one on this device, for the language, its region first', () => {
	const brazil = voice('Luciana', 'pt-BR');
	const portugal = voice('Joana', 'pt_PT');
	assert.equal(pickVoice([brazil, portugal], 'pt-PT'), portugal);
	assert.equal(pickVoice([brazil], 'pt-PT'), brazil);
	assert.equal(pickVoice([brazil, portugal], 'de'), null);
	const second = voice('Samantha', 'en-US', { default: true });
	assert.equal(pickVoice([voice('Albert', 'en-US'), second], 'en'), second);
	assert.equal(pickVoice([voice('Google', 'en-US', { localService: false })], 'en'), null);
});

test("on a Mac the plain voice is picked, whatever the system's own is", () => {
	// In the order Chromium listed them on macOS, 2026-12-31.
	const mac = [
		voice('Albert', 'en-US'), voice('Daniel', 'en-GB'),
		voice('Eddy (English (United States))', 'en-US'), voice('Samantha', 'en-US'),
		voice('Anna', 'de-DE', { default: true }), voice('Eddy (German (Germany))', 'de-DE'),
		voice('Amélie', 'fr-CA'), voice('Eddy (French (France))', 'fr-FR'),
		voice('Jacques', 'fr-FR'), voice('Thomas', 'fr-FR'),
		voice('Eddy (Spanish (Spain))', 'es-ES'), voice('Mónica', 'es-ES'), voice('Paulina', 'es-MX'),
		voice('Eddy (Japanese (Japan))', 'ja-JP'), voice('Kyoko', 'ja-JP'),
		voice('Eddy (Portuguese (Brazil))', 'pt-BR'), voice('Joana', 'pt-PT'), voice('Luciana', 'pt-BR')
	];
	assert.deepEqual(
		Object.fromEntries(SUPPORTED_LOCALES.map((l) => [l, pickVoice(mac, l)?.name])),
		{
			en: 'Samantha', de: 'Anna', fr: 'Thomas', es: 'Mónica', ja: 'Kyoko',
			'pt-PT': 'Joana', 'pt-BR': 'Luciana'
		}
	);
});

test('a new line replaces the one being said', () => {
	const { speaker, engine, problems } = setUp();
	speaker.line('Plank', 'en');
	engine.start();
	speaker.line('Squat', 'en');
	assert.deepEqual(engine.spoken, ['Plank', 'Squat']);
	assert.equal(engine.cancels, 1);
	assert.equal(engine.queue.length, 1);
	assert.deepEqual(problems, [null], 'cutting a line off is not a failure');
});

test('a line with nothing before it cancels nothing', () => {
	const { speaker, engine } = setUp();
	speaker.line('Plank', 'en');
	engine.start();
	engine.end();
	speaker.line('Squat', 'en');
	assert.equal(engine.cancels, 0);
});

test('a count waits for the line, and is dropped once its second has gone', () => {
	const { speaker, engine, wait } = setUp();
	speaker.line('Plank', 'en');
	speaker.count(3, 'en');
	assert.deepEqual(engine.spoken, ['Plank']);
	wait(COUNT_FRESH_MS);
	engine.end();
	assert.deepEqual(engine.spoken, ['Plank', '3']);
	speaker.count(2, 'en');
	wait(COUNT_FRESH_MS + 1);
	engine.end();
	assert.deepEqual(engine.spoken, ['Plank', '3']);
});

test('a line drops the count that was waiting', () => {
	const { speaker, engine } = setUp();
	speaker.line('Plank', 'en');
	speaker.count(1, 'en');
	speaker.line('Squat', 'en');
	engine.end();
	assert.deepEqual(engine.spoken, ['Plank', 'Squat']);
});

test('a line that never reports its end stops holding the counts back', () => {
	const { speaker, engine, wait } = setUp();
	speaker.line('Plank', 'en');
	engine.start();
	wait(budgetMs('Plank') - 1);
	speaker.count(3, 'en');
	assert.deepEqual(engine.spoken, ['Plank']);
	wait(1);
	speaker.count(2, 'en');
	assert.deepEqual(engine.spoken, ['Plank', '2']);
	assert.equal(engine.queue.length, 1, 'the stuck line is not left in front of it');
});

test('a line that reports only its end was heard', () => {
	const { speaker, engine, problems, wait } = setUp();
	speaker.line('Plank', 'en');
	engine.end();
	wait(SILENCE_MS);
	assert.deepEqual(problems, [null]);
});

test('stopping cuts the voice off and says nothing after', () => {
	const { speaker, engine, wait, problems } = setUp();
	speaker.line('Plank', 'en');
	speaker.count(3, 'en');
	speaker.stop();
	assert.equal(engine.cancels, 1);
	assert.equal(engine.queue.length, 0);
	wait(SILENCE_MS * 2);
	assert.deepEqual(engine.spoken, ['Plank']);
	assert.deepEqual(problems, []);
});

test('voices that load late say the newest line that was waiting', () => {
	const { speaker, engine, problems, wait } = setUp();
	engine.voices = [];
	speaker.line('Plank', 'en');
	speaker.count(3, 'en');
	speaker.line('Hold', 'en');
	assert.deepEqual(engine.spoken, []);
	engine.load([]);
	assert.deepEqual(engine.spoken, []);
	engine.load([voice('Anna', 'en-US')]);
	assert.deepEqual(engine.spoken, ['Hold']);
	engine.start();
	wait(SILENCE_MS);
	assert.deepEqual(problems, [null]);
});

test('voices that never load are reported, and one that comes later is used', () => {
	const { speaker, engine, problems, wait } = setUp();
	engine.voices = [];
	speaker.line('Plank', 'en');
	wait(SILENCE_MS);
	assert.deepEqual(problems, ['no_voice']);
	engine.load([voice('Anna', 'en-US')]);
	assert.deepEqual(engine.spoken, [], 'the moment for that line has gone');
	speaker.line('Hold', 'en');
	engine.start();
	assert.deepEqual(problems, ['no_voice', null]);
});

test('no voice for the language is reported and nothing is said in another', () => {
	const { speaker, engine, problems } = setUp();
	speaker.line('Planke', 'de');
	assert.deepEqual(engine.spoken, []);
	assert.deepEqual(problems, ['no_voice']);
});

test('a browser with no speech is reported', () => {
	const { speaker, problems } = setUp(null);
	speaker.line('Plank', 'en');
	speaker.stop();
	speaker.close();
	assert.deepEqual(problems, ['unsupported']);
});

test('each way a browser refuses a line has its own report', () => {
	for (const [error, problem] of [
		['not-allowed', 'blocked'],
		['voice-unavailable', 'no_voice'],
		['language-unavailable', 'no_voice'],
		['synthesis-failed', 'failed']
	]) {
		const { speaker, engine, problems, wait } = setUp();
		speaker.line('Plank', 'en');
		speaker.count(3, 'en');
		engine.fail(error);
		wait(SILENCE_MS);
		assert.deepEqual(problems, [problem], error);
		assert.deepEqual(engine.spoken, ['Plank'], error);
	}
});

test('an engine that takes lines and says none is reported, new lines or not', () => {
	const { speaker, problems, wait } = setUp();
	speaker.line('Plank', 'en');
	wait(SILENCE_MS / 2);
	speaker.line('Hold', 'en');
	wait(SILENCE_MS / 2);
	assert.deepEqual(problems, ['failed']);
});

test('an engine that throws is reported and never thrown on', (t) => {
	t.mock.method(console, 'warn', () => {});
	const { speaker, engine, problems } = setUp();
	engine.broken = true;
	speaker.line('Plank', 'en');
	speaker.stop();
	assert.deepEqual(problems, ['failed']);
	engine.broken = false;
	speaker.line('Hold', 'en');
	assert.deepEqual(engine.spoken, ['Hold']);
});

test('closing stops listening for voices', () => {
	const { speaker, engine } = setUp();
	assert.equal(engine.listeners.size, 1);
	speaker.close();
	assert.equal(engine.listeners.size, 0);
});
