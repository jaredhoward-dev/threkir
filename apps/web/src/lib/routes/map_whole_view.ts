import type * as maplibregl from 'maplibre-gl';
import { MAP_CONTROL_INK } from './basemap_contrast.ts';

// The one tap back to the framed view (docs/features/explore_map.md § The
// "Every map" baseline): the same button on every map that opens framed on
// something, shown only while the reader is away from that frame.

/// Whose the camera is, and whether the way back is offered.
export class FramedView {
	/// The camera is the reader's: nothing landing later may re-frame it.
	claimed = false;
	/// The reader has left the frame, so the way back shows.
	away = false;
	readonly #onchange: (away: boolean) => void;

	constructor(onchange: (away: boolean) => void = () => {}) {
		this.#onchange = onchange;
	}

	/// A drag, pinch, wheel or zoom button.
	readerMoved(): void {
		this.claimed = true;
		this.#set(true);
	}

	/// The reader pressed the way back: their own move, so the camera stays theirs.
	wentBack(): void {
		this.claimed = true;
		this.#set(false);
	}

	/// The page framed something new on the reader's request (a pick, a close).
	reframed(): void {
		this.claimed = false;
		this.#set(false);
	}

	#set(away: boolean): void {
		if (this.away === away) return;
		this.away = away;
		this.#onchange(away);
	}
}

export type WholeViewControl = maplibregl.IControl & { show(on: boolean): void; rename(name: string): void };

/// The one whole-view button every map draws, in MapLibre's control column:
/// a control group, so it takes the size, focus ring and stacking of the zoom
/// and compass buttons beside it. Hidden until `show(true)`.
export function wholeViewControl(id: string, name: string, run: () => void): WholeViewControl {
	let group: HTMLDivElement | null = null;
	let button: HTMLButtonElement | null = null;
	let shown = false;
	let label = name;
	return {
		onAdd() {
			group = document.createElement('div');
			group.className = 'maplibregl-ctrl maplibregl-ctrl-group';
			group.style.display = shown ? '' : 'none';
			button = document.createElement('button');
			button.type = 'button';
			button.className = `map-icon-control ${id}`;
			button.dataset.testid = id;
			button.title = label;
			button.setAttribute('aria-label', label);
			const glyph = document.createElement('span');
			glyph.className = 'material-symbols';
			glyph.setAttribute('aria-hidden', 'true');
			glyph.textContent = 'zoom_out_map';
			glyph.style.color = MAP_CONTROL_INK;
			glyph.style.fontSize = '1.25rem';
			glyph.style.lineHeight = '29px';
			button.appendChild(glyph);
			button.addEventListener('click', run);
			group.appendChild(button);
			return group;
		},
		onRemove() {
			group?.remove();
			group = null;
			button = null;
		},
		show(on: boolean) {
			shown = on;
			if (group) group.style.display = on ? '' : 'none';
		},
		rename(next: string) {
			label = next;
			if (!button) return;
			button.title = next;
			button.setAttribute('aria-label', next);
		},
	};
}
