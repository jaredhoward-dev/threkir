import { goto } from '$app/navigation';
import { page } from '$app/state';

/// No popstate by then means there is nothing further back.
const STEP_MS = 1000;

let walking: Promise<void> | null = null;

/**
 * Go back `entries` history entries, then one at a time until `done`, which is
 * asked after each step. One step alone is not enough: the skip link and every
 * in-page anchor add an entry for the same page, and SvelteKit fires no
 * navigation callback for them to be counted by.
 *
 * A second press while one is under way joins it rather than going further.
 */
export function backUntil(done: () => boolean | Promise<boolean>, entries = 1): Promise<void> {
	walking ??= new Promise<void>((resolve) => {
		let timer: ReturnType<typeof setTimeout>;
		const finish = () => {
			clearTimeout(timer);
			removeEventListener('popstate', step);
			walking = null;
			resolve();
		};
		const go = (n: number) => {
			timer = setTimeout(finish, STEP_MS);
			history.go(-n);
		};
		const step = async () => {
			clearTimeout(timer);
			if (await done()) finish();
			else go(1);
		};
		addEventListener('popstate', step);
		go(entries);
	});
	return walking;
}

/**
 * `backUntil` for closing something this page opened as its own entry. What
 * was changed in the address meanwhile (a filter) is kept: it was written on
 * the entry being left, and the one behind it still has the old address.
 */
export async function closeEntry(done: () => boolean | Promise<boolean>): Promise<void> {
	const { pathname, search } = location;
	await backUntil(done);
	if (location.pathname !== pathname || location.search === search) return;
	await goto(pathname + search, { replace: true, reset: false, state: page.state });
}

/**
 * Go back to the page the reader came from, past every entry this page added.
 * The address changes before the next page has loaded, and until it has, this
 * page and its back link are still on screen: a press then is ignored.
 */
export function leavePage(entries = 1): void {
	const here = location.pathname;
	if (page.url.pathname !== here) return;
	void backUntil(() => location.pathname !== here, entries);
}
