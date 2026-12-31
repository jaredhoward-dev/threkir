import type { Page } from '@playwright/test';

/**
 * Puts a voice that writes down what it is told in place of the browser's own,
 * which a test browser may not have. `voices` are the languages it speaks;
 * `null` is a browser with no speech at all. Call it before the first page.
 */
export async function stubSpeech(page: Page, voices: string[] | null = ['en-US']): Promise<void> {
	await page.addInitScript((langs) => {
		const set = (name: string, value: unknown) =>
			Object.defineProperty(window, name, { value, configurable: true });
		const spoken: string[] = [];
		set('spoken', spoken);
		if (!langs) {
			set('speechSynthesis', undefined);
			return;
		}
		type Line = { text: string; onstart?: () => void; onend?: () => void; onerror?: (e: object) => void };
		let line: Line | null = null;
		set(
			'SpeechSynthesisUtterance',
			class {
				constructor(public text: string) {}
			}
		);
		set('speechSynthesis', {
			getVoices: () =>
				langs.map((lang) => ({ lang, name: lang, localService: true, default: false })),
			addEventListener: () => {},
			removeEventListener: () => {},
			resume: () => {},
			speak: (next: Line) => {
				line = next;
				spoken.push(next.text);
				setTimeout(() => {
					if (line === next) next.onstart?.();
				}, 0);
				setTimeout(() => {
					if (line !== next) return;
					line = null;
					next.onend?.();
				}, 100);
			},
			cancel: () => {
				const cut = line;
				line = null;
				spoken.push('(cut)');
				cut?.onerror?.({ error: 'interrupted' });
			}
		});
	}, voices);
}

/** Everything said since the page opened; `(cut)` where a line was cut off. */
export function spokenLines(page: Page): Promise<string[]> {
	return page.evaluate(() => (window as unknown as { spoken: string[] }).spoken.slice());
}
