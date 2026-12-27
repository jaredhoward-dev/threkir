// jsdom ships no types; this is the one part of it the unit tests use.
declare module 'jsdom' {
	export class JSDOM {
		constructor(html?: string);
		readonly window: { DOMParser: typeof DOMParser };
	}
}
