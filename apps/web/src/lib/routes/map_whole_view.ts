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

/// One step of a map's own zoom pair (MapControlStack). The button's click
/// rides along as `originalEvent`, as MapLibre's NavigationControl does, so
/// every latch keyed on a reader's move (`if (e.originalEvent)` on
/// `zoomstart` / `moveend`) counts the buttons too; a bare `zoomIn()` reads
/// as the page's own move and a later resize or late data re-frames.
export function zoomStep(
	map: Pick<maplibregl.Map, 'zoomIn' | 'zoomOut'>,
	delta: 1 | -1,
	press: Event,
): void {
	const eventData = { originalEvent: press };
	if (delta > 0) map.zoomIn(undefined, eventData);
	else map.zoomOut(undefined, eventData);
}

export type WholeViewControl = maplibregl.IControl & { show(on: boolean): void };

/// Runs `apply` again whenever what it read has changed, until the returned
/// stop is called.
export type LabelWatch = (apply: () => void) => () => void;

/// The one whole-view button every map draws, in MapLibre's control column:
/// a control group, so it takes the size, focus ring and stacking of the zoom
/// and compass buttons beside it. Hidden until `show(true)`. Components take
/// it as `wholeViewControl` from map_whole_view.svelte.ts, which supplies the
/// `watch` that keeps the name in the reader's language.
export function buildWholeViewControl(
	id: string,
	name: () => string,
	run: () => void,
	watch: LabelWatch,
): WholeViewControl {
	let group: HTMLDivElement | null = null;
	let button: HTMLButtonElement | null = null;
	let stop: (() => void) | null = null;
	let shown = false;
	const label = () => {
		if (!button) return;
		const text = name();
		button.title = text;
		button.setAttribute('aria-label', text);
	};
	return {
		onAdd() {
			group = document.createElement('div');
			group.className = 'maplibregl-ctrl maplibregl-ctrl-group';
			group.style.display = shown ? '' : 'none';
			button = document.createElement('button');
			button.type = 'button';
			button.className = `map-icon-control ${id}`;
			button.dataset.testid = id;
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
			label();
			stop = watch(label);
			return group;
		},
		onRemove() {
			stop?.();
			stop = null;
			group?.remove();
			group = null;
			button = null;
		},
		show(on: boolean) {
			shown = on;
			if (group) group.style.display = on ? '' : 'none';
		},
	};
}
