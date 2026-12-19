import { auth } from '#lib/stores/auth.svelte.ts';
import { stravaArchiveStore } from './strava_archive_store';
import { importStravaZip, newStravaZipProgress, type StravaZipProgress } from './strava-zip';

/// The Strava archive import of this tab, held outside the page that starts
/// it. An import of a long history runs for many minutes, so it has to carry
/// on, and its result has to be there, when the runner leaves the page and
/// comes back; held by the page, coming back offered a second import of the
/// same file beside the first.
class StravaImportSession {
	#owner = $state.raw<string | null>(null);
	#progress = $state.raw<StravaZipProgress | null>(null);
	#result = $state.raw<StravaZipProgress | null>(null);
	#error = $state.raw<unknown>(null);

	#mine = $derived(this.#owner !== null && this.#owner === auth.user?.id);

	/// Counts so far, or null when nothing is running. Not limited to the
	/// account that started it: a second import must not start beside it.
	get running(): boolean {
		return this.#progress !== null;
	}
	get progress(): StravaZipProgress | null {
		return this.#mine ? this.#progress : null;
	}
	get result(): StravaZipProgress | null {
		return this.#mine ? this.#result : null;
	}
	get error(): unknown {
		return this.#mine ? this.#error : null;
	}

	dismiss(): void {
		this.#result = null;
		this.#error = null;
	}

	async start(file: File, readingLabel: string): Promise<void> {
		if (this.running) return;
		this.dismiss();
		this.#owner = auth.user?.id ?? null;
		this.#progress = newStravaZipProgress(readingLabel);
		window.addEventListener('beforeunload', confirmLeaving);
		try {
			this.#result = await importStravaZip(file, stravaArchiveStore(), (p) => {
				this.#progress = { ...p, leftOut: { ...p.leftOut } };
			});
		} catch (err) {
			this.#error = err;
		} finally {
			window.removeEventListener('beforeunload', confirmLeaving);
			this.#progress = null;
		}
	}
}

function confirmLeaving(event: BeforeUnloadEvent): void {
	event.preventDefault();
	event.returnValue = '';
}

export const stravaImport = new StravaImportSession();
