import type { Attachment } from 'svelte/attachments';

/// How far outside the viewport a list item starts drawing, so a reader who
/// scrolls at an ordinary pace never sees it arrive blank.
export const NEAR_VIEWPORT_MARGIN = '600px 0px';

/// A Svelte attachment that calls `onNear` once, the first time `node` comes
/// within `NEAR_VIEWPORT_MARGIN` of the viewport, then stops watching. For the
/// costly part of a list item (a drawn thumbnail), while the item's text and
/// link render at once: find-in-page, screen readers, keyboard focus and
/// anchors all reach every item, and only the drawing waits (decisions § 2733).
/// Without `IntersectionObserver` it calls `onNear` straight away, so the item
/// is drawn rather than left blank.
export function nearViewport(onNear: () => void): Attachment<Element> {
	return (node) => {
		if (typeof IntersectionObserver === 'undefined') {
			onNear();
			return;
		}
		let done = false;
		const io = new IntersectionObserver(
			(entries) => {
				if (done || !entries.some((e) => e.isIntersecting)) return;
				done = true;
				io.disconnect();
				onNear();
			},
			{ rootMargin: NEAR_VIEWPORT_MARGIN },
		);
		io.observe(node);
		return () => io.disconnect();
	};
}
