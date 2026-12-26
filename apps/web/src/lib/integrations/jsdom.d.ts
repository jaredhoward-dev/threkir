// jsdom ships no types; this is the part of it the unit tests use.
declare module 'jsdom' {
	export class JSDOM {
		constructor(html?: string, options?: { url?: string; pretendToBeVisual?: boolean });
		readonly window: Window & typeof globalThis;
	}
}
