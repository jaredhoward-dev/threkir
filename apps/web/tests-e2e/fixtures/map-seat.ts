import { expect, type Locator } from '@playwright/test';

const SPACE_MD = 16;
/// A phone's home indicator, in CSS px. A browser tab reports no inset, so
/// the sheet is measured under one written to `--safe-area-bottom`, the
/// token that is the app's only read of `env(safe-area-inset-bottom)`
/// (`map_control_stack_guard.test.ts` holds both halves of that).
const SYSTEM_BAR = 34;

/// The control stack's one seat (issue #1631 rule 7) and what ends above the
/// system bar (rule 1), measured on the rendered page: `stack` is a
/// `<prefix>-controls` MapControlStack, `sheet` the MapSheet lying over the
/// same map's foot on a phone. The sheet is measured twice: as the tab
/// reports it, and with a system bar at the screen's foot.
export async function expectStackSeat(stack: Locator, { sheet }: { sheet?: Locator } = {}) {
	await expect(stack).toBeVisible();
	const seat = () =>
		stack.evaluate((el) => {
			// The stack's own positioned box is the visible map; the host is the whole one.
			const host = ((el as HTMLElement).offsetParent as HTMLElement).offsetParent as HTMLElement;
			const frame = host.getBoundingClientRect();
			const box = el.getBoundingClientRect();
			const credit = host.querySelector<HTMLElement>('.maplibregl-ctrl-bottom-right .maplibregl-ctrl-attrib');
			const lit = credit && credit.offsetHeight > 0 ? credit.getBoundingClientRect() : null;
			return {
				fromEnd: frame.left + host.clientLeft + host.clientWidth - box.right,
				fromFoot: frame.top + host.clientTop + host.clientHeight - box.bottom,
				fromTop: box.top - (frame.top + host.clientTop),
				hostHeight: host.clientHeight,
				aboveCredit: lit ? lit.top - box.bottom : null,
				foot: box.bottom,
			};
		});

	const at = await seat();
	expect(Math.abs(at.fromEnd - SPACE_MD), 'the stack sits 1rem in from the end edge').toBeLessThanOrEqual(1);
	expect(at.fromTop, 'the stack is inside its map').toBeGreaterThanOrEqual(0);
	// The stack reads the credit's height as MapLibre fills it in.
	await expect
		.poll(async () => (await seat()).aboveCredit ?? 0, { message: 'the stack sits over the credit, not on it' })
		.toBeGreaterThanOrEqual(0);
	await expect
		.poll(async () => (await seat()).fromFoot, { message: 'the stack keeps at least 1rem above the map foot' })
		.toBeGreaterThanOrEqual(SPACE_MD - 1);

	if (!sheet) {
		expect(at.fromFoot, 'the stack takes the bottom seat, never mid-map').toBeLessThan(at.hostHeight / 2);
		return;
	}

	await expect(sheet).toBeVisible();
	const inset = () =>
		sheet.evaluate((el) => {
			const box = el.getBoundingClientRect();
			el.scrollTop = el.scrollHeight;
			const lastLine = Math.max(
				...Array.from(el.children, (child) => ((child as HTMLElement).offsetHeight > 0 ? child.getBoundingClientRect().bottom : -Infinity)),
			);
			return {
				top: box.top,
				overScreen: box.bottom - window.innerHeight,
				padding: parseFloat(getComputedStyle(el).paddingBottom) || 0,
				underLastLine: box.bottom - lastLine,
			};
		});
	const aboveSheet = async () => (await inset()).top - (await seat()).foot;
	await expect.poll(aboveSheet, { message: 'the stack stands above the sheet' }).toBeGreaterThanOrEqual(SPACE_MD - 1);
	const foot = await inset();
	expect(foot.overScreen, 'the sheet ends inside the screen').toBeLessThanOrEqual(1);
	expect(foot.padding, "the sheet's last line keeps its inset above the screen's foot").toBeGreaterThanOrEqual(SPACE_MD);

	const page = sheet.page();
	await page.evaluate((bar) => document.documentElement.style.setProperty('--safe-area-bottom', `${bar}px`), SYSTEM_BAR);
	try {
		await expect
			.poll(async () => (await inset()).padding, { message: 'the sheet pads the system bar on top of its own inset' })
			.toBeGreaterThanOrEqual(SPACE_MD + SYSTEM_BAR - 1);
		await expect
			.poll(async () => (await inset()).underLastLine, { message: "the sheet's last line clears the system bar" })
			.toBeGreaterThanOrEqual(SPACE_MD + SYSTEM_BAR - 1);
		await expect
			.poll(aboveSheet, { message: 'the stack keeps its gap above the sheet over a system bar' })
			.toBeGreaterThanOrEqual(SPACE_MD - 1);
		expect((await inset()).overScreen, 'the sheet still ends inside the screen').toBeLessThanOrEqual(1);
	} finally {
		await page.evaluate(() => document.documentElement.style.removeProperty('--safe-area-bottom'));
	}
}
