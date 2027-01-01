import { afterNavigate, goto } from '$app/navigation';
import { page } from '$app/state';
import { lastDeparture } from './nav_departure.ts';
import { leavePage } from './step_back.ts';
import { backTargetFrom, isBackTarget, type BackTarget } from './back_target.ts';

/**
 * A back link that returns to the page the reader came from in the app, and
 * names it: Races & courses with its `?show=` kept, the parks index, or plain
 * Back. With no in-app history (a shared link, a fresh tab) it is the page's
 * `fallback` parent. The link stays a real `<a href>`, so it opens in a new
 * tab and works before the script runs; `handle` pops history instead when
 * the target is the entry behind this one, which brings that page back with
 * its scroll and filters.
 *
 * The target is saved in this history entry's state, so coming back down
 * from a child page (a course, then back to its park) keeps it, and a reload
 * does too (`persistState`). A page that replaces its own entry and carries
 * `page.state` along keeps it as well. Pages that write their own shallow state pass
 * `page.state` along so the saved target survives, and set `stacked` to the
 * entries they pushed over their own (an opened preview), which the pop
 * steps over. Same-page hash entries (the skip link, an in-page anchor) have
 * no such count, so the pop keeps going back until the page is left.
 *
 * Call once during component init, like `smartBack`.
 */
export function referrerBack(fallback: BackTarget): {
	readonly href: string;
	readonly place: BackTarget['place'];
	handle: (e: MouseEvent) => void;
} {
	const savedBack = () => (isBackTarget(page.state.back?.target) ? page.state.back : undefined);

	// The layout mounts a page only once the sign-in is read, which can be after
	// the navigation that opened it was announced; no other follows.
	const mounted = savedBack();
	let target = $state<BackTarget>(mounted?.target ?? fallback);
	let pop = mounted?.pop === true;
	// Coming back to the entry written below is itself a shallow navigation, on
	// a page that has just mounted, so only a later one is skipped.
	let placed = false;

	afterNavigate((nav) => {
		if (nav.shallow && placed) return;
		placed = true;
		const saved = savedBack();
		if (saved) {
			target = saved.target;
			pop = saved.pop === true;
			// A reload hands the state over once; the entry needs it again for the next.
			if (nav.type !== 'enter') return;
		} else {
			const computed =
				nav.type === 'enter' ? fallback : backTargetFrom(lastDeparture(), page.url.pathname, fallback);
			target = computed;
			pop = computed !== fallback;
		}
		const shown = page.shallow?.url ?? page.url;
		void goto(`${shown.pathname}${shown.search}${shown.hash}`, {
			shallow: true,
			replace: true,
			persistState: true,
			state: { ...page.state, back: { target: $state.snapshot(target), pop } },
		});
	});

	return {
		get href() {
			return target.href;
		},
		get place() {
			return target.place;
		},
		handle(e: MouseEvent) {
			if (!pop || e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
			e.preventDefault();
			const stacked = page.state.stacked;
			leavePage(1 + (typeof stacked === 'number' && stacked > 0 ? Math.floor(stacked) : 0));
		},
	};
}
