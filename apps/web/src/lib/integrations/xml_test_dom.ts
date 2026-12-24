// Gives a node test process the `DOMParser` a browser has, so the importers'
// real XML path runs under `tsx --test`. Production code never imports this.

import { JSDOM } from 'jsdom';

export function installDomParser(): void {
	(globalThis as { DOMParser?: typeof DOMParser }).DOMParser ??= new JSDOM('').window.DOMParser;
}
