const EDGE_PX = 8;

/// For a panel that hangs from its trigger: where the panel would leave the
/// page, it moves over rather than off the screen or under the sidebar.
export function keepOnPage(panel: HTMLElement) {
	const place = () => {
		panel.style.translate = '';
		const box = panel.getBoundingClientRect();
		const page = (panel.closest('#main-content') ?? document.documentElement).getBoundingClientRect();
		const over = Math.min(0, page.right - EDGE_PX - box.right);
		const shift = Math.max(over, page.left + EDGE_PX - box.left);
		if (shift !== 0) panel.style.translate = `${Math.round(shift)}px`;
	};
	const resized = new ResizeObserver(place);
	resized.observe(panel);
	addEventListener('resize', place);
	place();
	return () => {
		resized.disconnect();
		removeEventListener('resize', place);
	};
}
