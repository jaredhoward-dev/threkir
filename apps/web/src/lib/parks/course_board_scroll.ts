import { COURSE_BOARD_HASH } from './park_courses.ts';

export interface BoardScrollStep {
	scroll: boolean;
	scrolledFor: string | null;
}

/**
 * Whether the course page brings its board into view for the address it is
 * on. A link to the board lands before the course has loaded, so the page
 * asks again when the board mounts; it also remounts the board whenever the
 * layout changes width (decisions § 3301), and that must not pull a reader
 * who has since scrolled away back to it. `scrolledFor` is the address
 * already scrolled for: one scroll per arrival at a board address.
 */
export function boardScrollStep(
	scrolledFor: string | null,
	url: { pathname: string; hash: string },
	boardMounted: boolean,
): BoardScrollStep {
	if (url.hash !== `#${COURSE_BOARD_HASH}`) return { scroll: false, scrolledFor: null };
	const address = `${url.pathname}${url.hash}`;
	if (!boardMounted || scrolledFor === address) return { scroll: false, scrolledFor };
	return { scroll: true, scrolledFor: address };
}
