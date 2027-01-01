import { m as tr } from '#lib/i18n/store.svelte.ts';
import { fetchDmImagesEnabled } from '#lib/core/data.ts';
import { DmImageEncodeError, encodeDmImage } from './dm_image_encode.ts';

export type PhotoPick = { thread: string; blob: Blob; preview: string };

/// The photo waiting to be sent from a message page (migration
/// 20271213121604): one at a time, shown only in the conversation it was
/// picked in. The page holds it, not the composer, so a pick outlives the
/// composer giving way to a request or a block.
export class PhotoDraft {
	/// Offered only while the server's gate is open.
	enabled = $state(false);
	preparing = $state(false);
	#pick = $state.raw<PhotoPick | null>(null);
	#thread: () => string | null;
	#onerror: (message: string | null) => void;
	readonly current = $derived.by(() => (this.#pick?.thread === this.#thread() ? this.#pick : null));

	constructor(thread: () => string | null, signedIn: () => boolean, onerror: (message: string | null) => void) {
		this.#thread = thread;
		this.#onerror = onerror;
		$effect(() => {
			if (signedIn()) void fetchDmImagesEnabled().then((on) => (this.enabled = on));
		});
		$effect(() => () => this.clear());
	}

	clear = () => {
		if (this.#pick) URL.revokeObjectURL(this.#pick.preview);
		this.#pick = null;
	};

	/// After a send: a photo picked while it was in flight stays.
	sent(photo: PhotoPick | null) {
		if (photo && this.#pick === photo) this.clear();
	}

	pick = async (input: HTMLInputElement) => {
		const file = input.files?.[0];
		const thread = this.#thread();
		if (!file || !thread) return;
		this.preparing = true;
		this.#onerror(null);
		try {
			const blob = await encodeDmImage(file);
			if (thread !== this.#thread()) return;
			this.clear();
			this.#pick = { thread, blob, preview: URL.createObjectURL(blob) };
		} catch (err) {
			this.#onerror(
				err instanceof DmImageEncodeError && err.kind === 'too_large'
					? tr('messages.photoTooLarge')
					: tr('messages.photoUnreadable'),
			);
		} finally {
			this.preparing = false;
			input.value = '';
		}
	};
}
